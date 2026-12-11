#!/usr/bin/env python3
"""Compose the selected profile, shell routing and a local Xray overlay.

Usage: routing.py compose <catalogue> <routing> <overlay-or-empty> <config> <view>
Matcher lists are OR-ed, individual native Xray rules are AND-ed. Only the
local, authenticated overlay may change outbounds or add native tag references.
"""

import copy
import hashlib
import ipaddress
import json
import os
import re
import sys

TUN = "ii-xray"
DNS_PORT = 10553
LAN = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16",
       "127.0.0.0/8", "224.0.0.0/4", "255.255.255.255/32", "::1/128", "fc00::/7", "fe80::/10", "ff00::/8"]
SPOTIFY = ["domain:scdn.co", "domain:spotify.com", "domain:spotifycdn.com"]
DOMAINS = {"domain", "full", "keyword", "regexp", "geosite", "dotless"}
ACTIONS = ("proxy", "direct", "block")
BOOTSTRAP = "https://1.1.1.1/dns-query"
HOST = re.compile(r"[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*\.?")
GEO = re.compile(r"[a-zA-Z0-9_.-]+(?:@[a-zA-Z0-9_.!-]+)?")
RAW_FIELDS = {"domain", "ip", "protocol", "network", "port", "sourceIP", "sourcePort"}


class Bad(ValueError):
    pass


def obj(value):
    if not isinstance(value, dict):
        raise Bad("expected a JSON object")
    return value


def items(value):
    if value is None:
        return []
    return value if isinstance(value, list) else [value]


def ip(value):
    try:
        return ipaddress.ip_address(value)
    except ValueError:
        return None


def cidr(value):
    try:
        return str(ipaddress.ip_network(value, strict=False))
    except ValueError:
        return ""


def host(value):
    if not isinstance(value, str):
        raise Bad("DNS endpoint is not a host name or IP")
    value = value.strip().strip("[]")
    addr = ip(value)
    if addr and "%" not in value:
        return str(addr)
    if not HOST.fullmatch(value) or len(value) > 253 or value.lower() == "localhost":
        raise Bad("DNS endpoint is not a host name or IP")
    return value.lower()


def matcher(text):
    if not isinstance(text, str) or not text.strip() or len(text) > 1024:
        raise Bad("empty or invalid route matcher")
    text = text.strip()
    k, sep, v = text.partition(":")
    if not sep or cidr(text):
        k, v = ("ip", text) if cidr(text) else ("domain", text)
    if k in ("process", "path"):
        raise Bad("Xray routing has no process/path matcher; edit or disable that rule")
    v = v.strip()
    if k in DOMAINS:
        if k == "geosite" and GEO.fullmatch(v):
            if v.lower().endswith(("@metacubex", "@sagernet", "@runetfreedom")):
                raise Bad("Xray uses packaged geodata; remove the legacy @source suffix")
            return "domain", "geosite:" + v.lower()
        if k == "regexp" and v:
            return "domain", "regexp:" + v  # compiled by Xray's RE2, never by Python
        if k == "dotless" and (not v or HOST.fullmatch(v)):
            return "domain", "dotless:" + v
        if k in ("domain", "full", "keyword") and HOST.fullmatch(v):
            return "domain", ("keyword:" if k == "keyword" else k + ":") + v.lower()
    if k == "ip" and (net := cidr(v)):
        return "ip", net
    if k == "geoip" and GEO.fullmatch(v) and "@" not in v:
        return "ip", "geoip:" + v.lower()
    if k == "protocol" and re.fullmatch(r"[a-z0-9_-]+", v):
        return "protocol", v
    # In particular, do not let an unprivileged _reroute supply ext:/file.
    raise Bad("unsupported or invalid Xray route matcher")


def raw_rule(rule):
    if not rule or set(rule) - RAW_FIELDS:
        raise Bad("use Xray rule fields (domain, ip, protocol, network, port, sourceIP, sourcePort)")
    rule = rule.copy()
    for k in ("domain", "ip", "protocol", "sourceIP"):
        if k not in rule:
            continue
        vs = items(rule[k])
        if not vs or not all(isinstance(v, str) for v in vs):
            raise Bad("empty or invalid Xray rule condition")
        if k == "domain":
            parsed = [matcher(v if ":" in v else "keyword:" + v) for v in vs]
            if any(field != "domain" for field, _ in parsed):
                raise Bad("not a domain condition")
            rule[k] = [v for _, v in parsed]
        elif k in ("ip", "sourceIP"):
            rule[k] = [matcher(v)[1] if v.startswith("geoip:") else cidr(v) for v in vs]
            if not all(rule[k]):
                raise Bad("not an IP condition")
        else:
            rule[k] = [matcher("protocol:" + v)[1] for v in vs]
    if "network" in rule and rule["network"] not in ("tcp", "udp", "tcp,udp", "udp,tcp"):
        raise Bad("network must be tcp, udp or tcp,udp")
    for k in ("port", "sourcePort"):
        if k in rule:
            v = rule[k]
            if isinstance(v, list):
                v = ",".join(str(p) for p in v)
            if not re.fullmatch(r"[0-9]{1,5}(?:-[0-9]{1,5})?(?:,[0-9]{1,5}(?:-[0-9]{1,5})?)*", str(v)):
                raise Bad("invalid port or port range")
            rule[k] = v
    return rule


def rules(routing, provider):
    for source, optional in ((routing.get("rules"), False), (provider.get("rules"), True)):
        for r in items(source):
            r = obj(r)
            if r.get("enabled", True) is False:
                continue
            action = r.get("action")
            if action not in ACTIONS:
                raise Bad("routing action: proxy | direct | block")
            if "match" not in r and not optional:
                clauses = [raw_rule({k: v for k, v in r.items() if k not in ("action", "enabled")})]
            else:
                fields = {}
                for text in items(r.get("match")):
                    try:
                        k, v = matcher(text)
                    except Bad:
                        if optional:
                            continue
                        raise
                    fields.setdefault(k, []).append(v)
                clauses = [{k: list(dict.fromkeys(v))} for k, v in fields.items()]
            for clause in clauses:
                yield action, clause


def dns_address(s, default, pins):
    if not s:
        return default
    s = obj(s)
    server = host(s.get("server"))
    if s.get("type") == "udp":
        if not ip(server):
            raise Bad("provider UDP DNS must be a numeric IP")
        return server
    if s.get("type") != "https":
        raise Bad("provider DNS type must be https or udp")
    if s.get("tlsName"):
        tls = host(s["tlsName"])
        if ip(server):
            if tls in pins and pins[tls] != [server]:
                raise Bad("conflicting provider DNS addresses for the same TLS name")
            pins[tls] = [server]
            server = tls
    path = s.get("path") or "/dns-query"
    if not isinstance(path, str) or not re.fullmatch(r"/[A-Za-z0-9._~/-]*", path):
        raise Bad("provider DoH has an invalid path")
    return "https://" + (f"[{server}]" if ":" in server else server) + path


def dial_hosts(outs):
    def domain(name):
        if isinstance(name, str) and HOST.fullmatch(name) and not ip(name):
            return "full:" + name.lower().rstrip(".")
        return ""

    for out in outs:
        settings = out["settings"]
        if d := domain(settings.get("address")):
            yield d
        for server in settings.get("servers", []):
            if d := domain(server.get("address")):
                yield d
        for peer in settings.get("peers", []):
            if d := domain(peer["endpoint"].rsplit(":", 1)[0]):
                yield d
        xh = out["streamSettings"].get("xhttpSettings") or {}
        for src in (xh, xh.get("extra", {})):
            if d := domain(src.get("downloadSettings", {}).get("address")):
                yield d


def rule(match, dst):
    return {"type": "field", **match, **dst}


def outbound(tag):
    return {"outboundTag": tag}


def compose(catalogue, options, overlay=None, custom_hash=""):
    catalogue, options = obj(catalogue), obj(options)
    provider = obj(options.get("provider") or {})
    for k in ("useProviderRules", "useProviderDns", "useProviderFragment", "fakeip"):
        if k in options and not isinstance(options[k], bool):
            raise Bad(f"{k}: true | false")
    for k in ("hysteria2UpMbps", "hysteria2DownMbps"):
        v = options.get(k, 0)
        if type(v) is not int or not 0 <= v <= 100000:
            raise Bad(f"{k}: expected Mbps in 0..100000")
    final = options.get("final", "proxy")
    if final == "provider":
        final = provider.get("final", "proxy")
    if final not in ("proxy", "direct"):
        raise Bad("routing.final: proxy | direct | provider")
    choices = catalogue["profiles"]
    active = next((p for p in choices if p["tag"] == catalogue["profile"]), None)
    if not active:
        raise Bad("selected profile is not in the subscription")
    members = copy.deepcopy(active["outbounds"])
    balancer = active.get("balancer")
    if not balancer:
        members[0]["tag"] = "proxy"
    targets = {"direct": outbound("direct"), "block": outbound("block"),
               "proxy": {"balancerTag": "proxy"} if balancer else outbound("proxy")}

    for o in members:
        st = o.get("streamSettings", {})
        if o["protocol"] == "hysteria":
            speeds = {dst: f"{options[k]} mbps" for k, dst in (("hysteria2UpMbps", "brutalUp"),
                      ("hysteria2DownMbps", "brutalDown")) if options.get(k)}
            if speeds:
                st.setdefault("finalmask", {}).setdefault("quicParams", {}).update(congestion="brutal", **speeds)
        elif options.get("useProviderFragment", True) and provider.get("fragment") is True and st.get("security") in ("tls", "reality"):
            masks = st.setdefault("finalmask", {}).setdefault("tcp", [])
            if not any(m["type"] == "fragment" for m in masks) and st.get("network") != "kcp":
                masks.append({"type": "fragment", "settings": {"packets": "tlshello", "length": "100-200", "interval": "5-10"}})

    pdns = obj(provider.get("dns") or {}) if options.get("useProviderDns", True) else {}
    remote = host(options.get("remoteDns") or "8.8.8.8")
    pins = {}
    addresses = {
        "direct": dns_address(pdns.get("domestic"), BOOTSTRAP, pins),
        "proxy": dns_address(pdns.get("remote"), f"https://{f'[{remote}]' if ':' in remote else remote}/dns-query", pins),
    }
    hosts = {"localhost": ["127.0.0.1", "::1"]}
    for d, vals in obj(pdns.get("hosts") or {}).items():
        if HOST.fullmatch(d) and d.lower() != "localhost":
            ips = [str(a) for v in items(vals) if isinstance(v, str) and "%" not in v and (a := ip(v))]
            if ips:
                hosts[d] = ips
    hosts.update(pins)
    bootstrap_domains = list(dict.fromkeys((*dial_hosts(members), *(
        "full:" + name for addr in addresses.values() if addr.startswith("https://")
        for name in [addr[8:].split("/", 1)[0]] if HOST.fullmatch(name) and not ip(name)))))
    ds = [dict(address=BOOTSTRAP, tag="dns-direct", domains=bootstrap_domains, skipFallback=True, finalQuery=True)] if bootstrap_domains else []

    def dns_server(action, **kw):
        return {"address": addresses[action], "tag": "dns-" + action, "finalQuery": True, **kw}

    rr = [rule({"inboundTag": ["dns-direct"]}, targets["direct"]),
          rule({"inboundTag": ["dns-proxy"]}, targets["proxy"]),
          rule({"inboundTag": ["dns-local-v4", "dns-local-v6"]}, outbound("dns")),
          rule({"inboundTag": ["tun-in"], "port": 53}, outbound("dns")),
          rule({"ip": LAN}, targets["direct"])]
    fake = options.get("fakeip") or options.get("useProviderDns", True) and provider.get("fakeip") is True
    dns_policy = []
    if fake:
        ds.append(dns_server("proxy", domains=SPOTIFY, skipFallback=True))
    for action, condition in rules(options, provider if options.get("useProviderRules", True) else {}):
        rr.append(rule(condition, targets[action]))
        if set(condition) == {"domain"}:
            domains = condition["domain"]
            if action == "block":
                dns_policy.append({"action": "return", "rCode": 3, "domain": domains})
            else:
                dns_policy.append({"action": "hijack", "qType": "1,28", "domain": domains})
                if fake and action == "proxy":
                    ds.append({"address": "fakedns", "domains": domains, "skipFallback": True, "finalQuery": True})
                else:
                    ds.append(dns_server(action, domains=domains, skipFallback=True))
    if fake and final == "proxy":
        ds.append({"address": "fakedns", "finalQuery": True})
    ds.append(dns_server(final))

    dns_inbounds = [{"tag": "dns-local-v" + str(ver), "listen": addr, "port": DNS_PORT,
                     "protocol": "tunnel", "settings": {"address": "1.1.1.1", "port": 53, "network": "tcp,udp"}}
                    for ver, addr in ((4, "127.0.0.1"), (6, "::1"))]
    config = {
        "log": {"loglevel": "warning"},
        "dns": {"hosts": hosts, "servers": ds, "disableFallbackIfMatch": True, "queryStrategy": "UseIP"},
        "inbounds": [{"tag": "tun-in", "protocol": "tun", "settings": {
            "name": TUN, "mtu": 1500, "gateway": ["172.31.255.1/30", "fdfe:dcba:9876::1/126"],
            # More specific than a physical default gateway, not than local LAN routes.
            "autoSystemRoutingTable": ["0.0.0.0/1", "128.0.0.0/1", "::/1", "8000::/1"],
            "autoOutboundsInterface": "auto",
        }, "sniffing": {"enabled": True, "destOverride": ["http", "tls", "quic"] + (["fakedns"] if fake else []),
                        "routeOnly": True}}] + dns_inbounds,
        # Fail closed even when a requested balancer has no healthy node.
        "outbounds": [{"protocol": "blackhole", "tag": "block"},
                      {"protocol": "freedom", "tag": "direct", "streamSettings": {"sockopt": {"domainStrategy": "ForceIP"}}},
                      {"protocol": "dns", "tag": "dns", "settings": {"rules": dns_policy}}] + members,
        "routing": {"domainStrategy": "IPOnDemand", "rules": rr + [rule({"network": "tcp,udp"}, targets[final])]},
    }
    if fake:
        config["fakedns"] = [{"ipPool": "198.18.0.0/15", "poolSize": 65535},
                             {"ipPool": "2001:2::/48", "poolSize": 65535}]
    if balancer:
        config["routing"]["balancers"] = [balancer]
        for k in ("observatory", "burstObservatory"):
            if k in active:
                config[k] = active[k]
    apply_overlay(config, overlay or {})
    ordered = choices
    if provider.get("sort") == "name":
        ordered = sorted(choices, key=lambda p: [(0, int(x)) if x.isdigit() else (1, x.casefold())
                         for x in re.split(r"(\d+)", p["tag"]) if x])
    view = {"profile": active["tag"], "routing": options, "customHash": custom_hash, "profiles": [
        {"tag": p["tag"], "base": p["base"], "type": p["base"], "insecure": p["insecure"], "xray": True} for p in ordered]}
    return config, view


def apply_overlay(config, overlay):
    """Keep the tunnel, DNS interception and failsafe default owned by the service."""
    overlay = obj(overlay)
    if set(overlay) - {"log", "outbounds", "routing", "dns"}:
        raise Bad("Xray overlay accepts log, outbounds, routing and dns only")
    extra = obj(overlay.get("routing") or {})
    if set(extra) - {"rules", "domainStrategy"}:
        raise Bad("Xray overlay routing accepts rules and domainStrategy only")
    tags = {o["tag"] for o in config["outbounds"]}
    for o in items(overlay.get("outbounds")):
        o = obj(o)
        t = o.get("tag")
        if not isinstance(t, str) or not t or t in tags:
            raise Bad("overlay outbound is missing a tag or overrides a generated tag")
        config["outbounds"].append(o)
        tags.add(t)
    balancers = {b["tag"] for b in config["routing"].get("balancers", [])}
    custom = []
    for r in items(extra.get("rules")):
        r = obj(r)
        if ("outboundTag" in r) == ("balancerTag" in r) or (
                "outboundTag" in r and r["outboundTag"] not in tags) or (
                "balancerTag" in r and r["balancerTag"] not in balancers):
            raise Bad("overlay route references an unknown or ambiguous outbound/balancer tag")
        custom.append(r)
    config["routing"]["rules"][4:4] = custom  # after DNS redirects, before generated routes
    if "domainStrategy" in extra:
        if extra["domainStrategy"] not in ("AsIs", "IPIfNonMatch", "IPOnDemand"):
            raise Bad("invalid overlay domainStrategy")
        config["routing"]["domainStrategy"] = extra["domainStrategy"]
    if "log" in overlay:
        config["log"].update(obj(overlay["log"]))
    if "dns" in overlay:
        dns = obj(overlay["dns"])
        if set(dns) - {"hosts", "disableCache", "queryStrategy"}:
            raise Bad("Xray overlay DNS accepts hosts, disableCache and queryStrategy only")
        config["dns"]["hosts"].update(obj(dns.get("hosts") or {}))
        config["dns"].update({k: v for k, v in dns.items() if k != "hosts"})


def main(argv):
    if len(argv) != 7 or argv[1] != "compose":
        return 2
    _, _, base, options, overlay, config, view = argv
    try:
        def read(path):
            with open(path, "rb") as f:
                return f.read()

        raw_overlay = read(overlay) if overlay else b""
        c, v = compose(json.loads(read(base)), json.loads(read(options)), json.loads(raw_overlay or b"{}"),
                       hashlib.sha256(raw_overlay).hexdigest() if overlay else "")
        for path, data in ((config, c), (view, v)):
            fd = os.open(path, os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False)
    except Bad as e:
        print(f"ERR:{e}")
        return 1
    except (OSError, ValueError, TypeError, KeyError, RecursionError):
        print("ERR:Could not compose the Xray configuration")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
