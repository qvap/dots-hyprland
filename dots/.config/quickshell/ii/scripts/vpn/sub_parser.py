#!/usr/bin/env python3
"""Import subscription nodes into a private, Xray-native profile catalogue.

Usage: sub_parser.py <catalogue.json> <subscription>
Only client outbounds are imported, never the provider's inbounds, scripts,
local files or socket/dialer settings. Xray checks each node without starting.
"""

import base64
import binascii
import ipaddress
import json
import os
import re
import subprocess
import sys
from urllib.parse import parse_qsl, unquote, urlsplit

PROTOCOLS = {"vless", "vmess", "trojan", "hysteria", "shadowsocks", "socks", "http", "wireguard"}
ALIASES = {"hy2": "hysteria", "hysteria2": "hysteria", "ss": "shadowsocks", "socks5": "socks",
           "https": "http", "wg": "wireguard"}
HELPERS = {"freedom", "blackhole", "dns", "loopback", "direct", "block", "selector", "urltest"}
TRANSPORTS = {"raw": "rawSettings", "ws": "wsSettings", "xhttp": "xhttpSettings", "grpc": "grpcSettings",
              "httpupgrade": "httpupgradeSettings", "kcp": "kcpSettings", "hysteria": "hysteriaSettings"}
TRANSPORT_ALIASES = {"tcp": "raw", "websocket": "ws", "splithttp": "xhttp", "mkcp": "kcp"}
STREAM_FIELDS = {
    "ws": "host path headers heartbeatPeriod", "httpupgrade": "host path headers",
    "grpc": "serviceName authority multiMode idle_timeout health_check_timeout permit_without_stream initial_windows_size",
    "xhttp": "host path mode headers xPaddingBytes noGRPCHeader noSSEHeader scMaxEachPostBytes scMinPostsIntervalMs "
             "scMaxBufferedPosts scStreamUpServerSecs xPaddingObfsMode xPaddingKey xPaddingHeader xPaddingPlacement "
             "xPaddingMethod uplinkHTTPMethod sessionPlacement sessionKey seqPlacement seqKey uplinkDataPlacement "
             "uplinkDataKey uplinkChunkSize",
    "kcp": "mtu tti uplinkCapacity downlinkCapacity congestion readBufferSize writeBufferSize seed",
    "hysteria": "version auth udpIdleTimeout",
}
TLS_FIELDS = ("serverName fingerprint alpn minVersion maxVersion cipherSuites enableSessionResumption "
              "echConfigList pinnedPeerCertSha256 verifyPeerCertByName disableSystemRoot")
PROBE = "https://www.gstatic.com/generate_204"
MAX_BODY = 16 << 20
MAX_NODES = 512


class Rejected(ValueError):
    pass


def obj(value):
    if not isinstance(value, dict):
        raise Rejected("expected a JSON object")
    return value


def take(value, keys):
    return {k: value[k] for k in keys.split() if k in value}


def need_text(value):
    if not isinstance(value, str) or not value.strip() or len(value) > 65536:
        raise Rejected("missing or invalid client credentials")
    return value


def address(value):
    raw = need_text(value).strip().strip("[]")
    try:
        if "%" not in raw:
            return str(ipaddress.ip_address(raw))
    except ValueError:
        pass
    name = raw.rstrip(".").encode("idna").decode("ascii").lower()
    if not re.fullmatch(r"[a-z0-9_-]+(?:\.[a-z0-9_-]+)*", name) or len(name) > 253:
        raise Rejected("invalid server address")
    return name


def port(value):
    if isinstance(value, bool) or not re.fullmatch(r"[0-9]{1,5}", str(value)) or not 1 <= int(value) <= 65535:
        raise Rejected("invalid server port")
    return int(value)


def endpoint(host, number):
    host = address(host)
    return f"[{host}]:{port(number)}" if ":" in host else f"{host}:{port(number)}"


def truth(value):
    return str(value).lower() in ("true", "yes", "1")


def b64(text):
    s = re.sub(r"\s+", "", unquote(text))
    return base64.b64decode(s + "=" * (-len(s) % 4), altchars=b"-_", validate=True).decode("utf-8-sig")


def label(value, default="node"):
    if isinstance(value, str):
        value = "".join(c if c.isprintable() else " " for c in value).strip()
        if value and "://" not in value:
            return value[:160]
    return default


def transport_name(name):
    if isinstance(name, str):
        name = TRANSPORT_ALIASES.get(name.lower(), name.lower())
        if name in TRANSPORTS:
            return name
    raise Rejected("transport not supported by this Xray importer")


def finalmask(value):
    value = obj(value)
    masks = {}
    if "quicParams" in value:
        q = obj(value["quicParams"])
        masks["quicParams"] = take(q, "congestion brutalUp brutalDown debug initStreamReceiveWindow "
                                    "maxStreamReceiveWindow initConnectionReceiveWindow maxConnectionReceiveWindow "
                                    "maxIdleTimeout keepAlivePeriod disablePathMTUDiscovery maxIncomingStreams")
        if "udpHop" in q:
            masks["quicParams"]["udpHop"] = take(obj(q["udpHop"]), "ports interval")
    for kind in ("tcp", "udp"):
        allowed = {"fragment": "packets length interval maxSplit"} if kind == "tcp" else {
            "salamander": "password packetSize", "header-dns": "domain", "header-dtls": "",
            "header-srtp": "", "header-utp": "", "header-wechat": "", "header-wireguard": "",
            "mkcp-original": "", "mkcp-aes128gcm": "password",
        }
        if kind in value:
            masks[kind] = []
            for entry in value[kind]:
                t = obj(entry).get("type")
                if t not in allowed:
                    raise Rejected("unsupported FinalMask type")
                masks[kind].append({"type": t, "settings": take(obj(entry.get("settings", {})), allowed[t])})
    return masks


def stream_settings(raw, host, depth=0):
    """Project known client wire fields. Apply the same boundary to XHTTP downloadSettings."""
    raw = obj(raw)
    net = transport_name(raw.get("network") or "raw")
    sec = raw.get("security") or "none"
    if sec not in ("none", "tls", "reality"):
        raise Rejected("unsupported transport security")
    out = {"network": net, "security": sec, "sockopt": {"domainStrategy": "ForceIP"}}
    key = TRANSPORTS[net]
    old_key = {"raw": "tcpSettings", "xhttp": "splithttpSettings"}.get(net, key)
    props = obj(raw.get(key) or raw.get(old_key) or {})
    insecure = False
    if net == "raw":
        if "header" in props:
            h = obj(props["header"])
            if h.get("type") not in ("none", "http"):
                raise Rejected("unsupported RAW header")
            out[key] = {"header": take(h, "type")}
            if h.get("type") == "http" and "request" in h:
                out[key]["header"]["request"] = take(obj(h["request"]), "version method path headers")
    else:
        out[key] = take(props, STREAM_FIELDS[net])
    if net == "xhttp":
        # Native extra overrides transport fields; preserve it as a nested
        # object rather than serializing it back through a URI or another core.
        for src, dst in [(props, out[key]), (obj(props.get("extra") or {}), None)]:
            if dst is None:
                if not src:
                    continue
                dst = out[key].setdefault("extra", take(src, STREAM_FIELDS[net]))
            if "xmux" in src:
                dst["xmux"] = take(obj(src["xmux"]), "maxConcurrency maxConnections cMaxReuseTimes "
                                    "hMaxRequestTimes hMaxReusableSecs hKeepAlivePeriod")
            if "downloadSettings" in src:
                if depth:
                    raise Rejected("nested XHTTP download chain")
                download = obj(src["downloadSettings"])
                peer = address(download["address"]) if "address" in download else host
                d, requested_insecure = stream_settings(download, peer, depth + 1)
                if "address" in download:
                    d["address"] = peer
                if "port" in download:
                    d["port"] = port(download["port"])
                dst["downloadSettings"] = d
                insecure |= requested_insecure
    if sec == "tls":
        ts = obj(raw.get("tlsSettings") or {})
        if ts.get("certificates"):
            raise Rejected("subscription TLS certificate files or client certificates are not imported")
        if ts.get("echConfigList", "").startswith("file:"):
            raise Rejected("subscription ECH file is not imported")
        out["tlsSettings"] = take(ts, TLS_FIELDS)
        insecure |= truth(ts.get("allowInsecure")) or truth(ts.get("insecure"))
    elif sec == "reality":
        rs = obj(raw.get("realitySettings") or {})
        reality = take(rs, "serverName fingerprint shortId spiderX mldsa65Verify")
        reality["password"] = need_text(rs.get("password") or rs.get("publicKey"))
        reality.setdefault("serverName", host)
        reality.setdefault("fingerprint", "chrome")
        out["realitySettings"] = reality
    if raw.get("finalmask"):
        out["finalmask"] = finalmask(raw["finalmask"])
    return out, insecure


def one_server(settings):
    for field in ("vnext", "servers"):
        if field in settings:
            v = settings[field]
            if not isinstance(v, list) or len(v) != 1:
                raise Rejected("outbound must have one server (use a balancer for several)")
            server = obj(v[0]).copy()
            if "users" in server:
                users = server.pop("users")
                if not isinstance(users, list) or len(users) != 1:
                    raise Rejected("outbound must have one client account")
                server.update(obj(users[0]))
            return server
    return settings.copy()


def native(raw, tag):
    declared = str(raw.get("protocol", "")).lower()
    proto = ALIASES.get(declared, declared)
    if proto not in PROTOCOLS:
        raise Rejected("protocol not supported by this Xray importer")
    original = obj(raw.get("settings") or {})
    stream = obj(raw.get("streamSettings") or {}).copy()
    if proto == "wireguard":
        peers = []
        for p in original.get("peers") or []:
            p = obj(p)
            u = urlsplit("//" + need_text(p.get("endpoint")))
            peer = take(p, "publicKey preSharedKey allowedIPs keepAlive")
            peer["publicKey"] = need_text(peer.get("publicKey"))
            peer["endpoint"] = endpoint(u.hostname, u.port)
            peers.append(peer)
        if not peers:
            raise Rejected("WireGuard peer is missing")
        settings = take(original, "address mtu reserved domainStrategy")
        settings.update(secretKey=need_text(original.get("secretKey")), peers=peers, noKernelTun=True)
        out = {"protocol": proto, "settings": settings,
               "streamSettings": {"sockopt": {"domainStrategy": "ForceIP"}}}
        return {"tag": tag, "base": proto, "outbounds": [out], "insecure": False}

    src = one_server(original)
    host = address(src.get("address") or src.get("server"))
    settings = {"address": host, "port": port(src.get("port") or src.get("server_port"))}
    display = proto
    if proto in ("vless", "vmess"):
        settings["id"] = need_text(src.get("id"))
        if proto == "vless":
            settings.update(encryption=src.get("encryption") or "none", **take(src, "flow"))
        else:
            if str(src.get("alterId") or "0") != "0":
                raise Rejected("legacy VMess (nonzero alterId) is unsupported")
            settings["security"] = src.get("security") or "auto"
    elif proto == "trojan":
        settings["password"] = need_text(src.get("password"))
    elif proto == "shadowsocks":
        if src.get("plugin") or original.get("plugin"):
            raise Rejected("Shadowsocks plugins are not supported")
        settings.update(method=need_text(src.get("method")), password=need_text(src.get("password")))
    elif proto == "hysteria":
        h = obj(stream.get("hysteriaSettings") or {}).copy()
        version = str(src.get("version") or h.get("version") or (2 if declared != "hysteria" else 1))
        if version != "2" or str(h.get("version", 2)) != "2":
            raise Rejected("Xray supports Hysteria2, not Hysteria 1")
        if stream.get("network", "hysteria") != "hysteria" or stream.get("security", "tls") != "tls":
            raise Rejected("Hysteria2 requires Hysteria transport with TLS")
        h["auth"] = need_text(h.get("auth") or src.get("auth") or src.get("password"))
        h["version"] = settings["version"] = 2
        stream.update(network="hysteria", security="tls", hysteriaSettings=h)
        mask = obj(stream.get("finalmask") or {}).copy()
        obfs = h.get("obfs") or src.get("obfs")
        if obfs:
            if obfs != "salamander" or "udp" in mask:
                raise Rejected("unsupported or ambiguous Hysteria2 obfuscation")
            password = h.get("obfsPassword") or src.get("obfsPassword")
            mask["udp"] = [{"type": "salamander", "settings": {"password": need_text(password)}}]
        if mask:
            stream["finalmask"] = mask
        display = "hysteria2"
    else:
        if proto == "socks" and str(src.get("version", "5")) not in ("5", "5.0"):
            raise Rejected("only SOCKS5 is supported")
        if src.get("user"):
            settings.update({"user": src["user"], "pass": src.get("pass") or ""})
    wire, insecure = stream_settings(stream, host)
    out = {"protocol": proto, "settings": settings, "streamSettings": wire}
    if proto in ("socks", "http"):
        user = settings.pop("user", "")
        password = settings.pop("pass", "")
        if user:
            settings["users"] = [{"user": user, "pass": password}]
        out["settings"] = {"servers": [settings]}
    return {"tag": tag, "base": display, "outbounds": [out], "insecure": insecure}


def link_stream(q, default="none"):
    net = transport_name(q.get("type") or "raw")
    s = {"network": net, "security": q.get("security") or default}
    if net in ("ws", "httpupgrade", "xhttp"):
        t = dict(take(q, "host path"))
        if q.get("ed") and net in ("ws", "httpupgrade"):
            path = t.get("path") or "/"
            if not re.search(r"[?&]ed=", path):
                t["path"] = f"{path}{'&' if '?' in path else '?'}ed={int(q['ed'])}"
        if net == "xhttp":
            t.update(take(q, "mode"))
            if q.get("extra"):
                t["extra"] = obj(json.loads(q["extra"]))
        s[TRANSPORTS[net]] = t
    elif net == "grpc":
        if q.get("mode") not in (None, "", "gun", "multi"):
            raise Rejected("unsupported gRPC mode")
        s["grpcSettings"] = {"serviceName": q.get("servicename") or q.get("path") or "",
                             "multiMode": q.get("mode") == "multi", **take(q, "authority")}
    elif net == "raw" and q.get("headertype") not in (None, "none", ""):
        s["rawSettings"] = {"header": {"type": q["headertype"], "request": {
            "path": (q.get("path") or "/").split(","),
            "headers": {"Host": q["host"].split(",")} if q.get("host") else {},
        }}}
    elif net == "kcp":
        s["kcpSettings"] = {**take(q, "seed"), **{k: int(q[k]) for k in ("mtu", "tti") if q.get(k)}}
        if q.get("headertype") not in (None, "", "none") and not q.get("fm"):
            raise Rejected("legacy mKCP header requires a FinalMask configuration")
    if s["security"] == "reality":
        s["realitySettings"] = {dst: q[k] for k, dst in (
            ("sni", "serverName"), ("fp", "fingerprint"), ("pbk", "password"), ("sid", "shortId"),
            ("spx", "spiderX"), ("pqv", "mldsa65Verify")) if q.get(k)}
    elif s["security"] == "tls":
        t = {dst: q[k] for k, dst in (("sni", "serverName"), ("fp", "fingerprint"), ("ech", "echConfigList"),
                                     ("pcs", "pinnedPeerCertSha256"), ("vcn", "verifyPeerCertByName")) if q.get(k)}
        if q.get("alpn"):
            t["alpn"] = [x.strip() for x in q["alpn"].split(",") if x.strip()]
        t["allowInsecure"] = any(truth(q.get(k)) for k in ("allowinsecure", "allow_insecure", "insecure"))
        s["tlsSettings"] = t
    if q.get("fm"):
        s["finalmask"] = obj(json.loads(q["fm"]))
    return s


def share(line):
    scheme, body = line.split("://", 1)
    scheme = scheme.lower()
    if scheme == "vmess" and "@" not in body:
        d = obj(json.loads(b64(body)))
        q = {"type": d.get("net") or "tcp", "security": d.get("tls") or "none", "sni": d.get("sni") or d.get("host"),
             "fp": d.get("fp"), "alpn": d.get("alpn"), "host": d.get("host"), "path": d.get("path"),
             "headertype": d.get("type"), "servicename": d.get("path")}
        q = {k: v for k, v in q.items() if v not in (None, "")}
        return native({"protocol": scheme, "settings": {"address": d.get("add"), "port": d.get("port"),
                       "id": d.get("id"), "security": d.get("scy"), "alterId": d.get("aid")},
                       "streamSettings": link_stream(q)}, label(d.get("ps"), address(d.get("add"))))
    if scheme == "ss":
        rest, _, name = body.partition("#")
        rest, _, query = rest.partition("?")
        if dict(parse_qsl(query)).get("plugin"):
            raise Rejected("Shadowsocks plugins are not supported")
        if "@" not in rest:
            rest = b64(rest)
        creds, server = rest.rsplit("@", 1)
        creds = unquote(creds)
        if ":" not in creds:
            creds = b64(creds)
        method, password = creds.split(":", 1)
        u = urlsplit("//" + server)
        return native({"protocol": "shadowsocks", "settings": {"address": u.hostname, "port": u.port,
                       "method": method, "password": password}}, label(unquote(name), address(u.hostname)))
    if ALIASES.get(scheme, scheme) not in PROTOCOLS or scheme == "hysteria":
        raise Rejected("share-link protocol not supported by this Xray importer")
    u = urlsplit(line)
    host = address(u.hostname)
    q = {k.lower(): v for k, v in parse_qsl(u.query, keep_blank_values=True)}
    name = label(unquote(u.fragment), host)
    default_port = {"socks": 1080, "socks5": 1080, "http": 80, "wireguard": 51820, "wg": 51820}
    s = {"address": host, "port": u.port if u.port is not None else default_port.get(scheme, 443)}
    secret = unquote(u.username or "")
    if scheme in ("vless", "vmess"):
        s["id"] = secret
        s["encryption" if scheme == "vless" else "security"] = q.get("encryption")
        if scheme == "vless" and q.get("flow"):
            s["flow"] = q["flow"]
    elif scheme in ("trojan", "hysteria2", "hy2"):
        s["password"] = secret
        if u.password is not None:
            s["password"] += ":" + unquote(u.password)
    elif scheme in ("wireguard", "wg"):
        p = {"publicKey": q.get("publickey") or q.get("peerpublickey"), "endpoint": endpoint(host, s["port"]),
             "allowedIPs": ["0.0.0.0/0", "::/0"]}
        if q.get("presharedkey") or q.get("psk"):
            p["preSharedKey"] = q.get("presharedkey") or q["psk"]
        s = {"secretKey": secret or q.get("privatekey"), "address": re.split(r"[,\s]+", q.get("address") or "172.16.0.2/32"),
             "peers": [p]}
        if q.get("mtu"):
            s["mtu"] = int(q["mtu"])
        if q.get("reserved"):
            s["reserved"] = [int(x) for x in q["reserved"].split(",")]
    else:
        s.update({"user": secret, "pass": unquote(u.password or "")})
    if scheme in ("hysteria2", "hy2"):
        q = dict(q, type="hysteria", security="tls")
        s.update(version=2, obfs=q.get("obfs"), obfsPassword=q.get("obfs-password") or q.get("obfspassword"))
    st = link_stream(q, "tls" if scheme in ("trojan", "https") else "none")
    if scheme in ("hysteria2", "hy2"):
        speeds = {dst: v if re.search(r"[a-z]", v, re.I) else v + " mbps"
                  for key, dst in (("up", "brutalUp"), ("down", "brutalDown"))
                  if (v := q.get(key + "mbps") or q.get(key + "_mbps") or q.get(key))}
        if speeds:
            st.setdefault("finalmask", {}).setdefault("quicParams", {}).update(congestion="brutal", **speeds)
    return native({"protocol": scheme, "settings": s, "streamSettings": st}, name)


def xray_accepts(config):
    """No run, even for validation of an untrusted subscription."""
    command = ["xray", "run", "-test", "-format", "json", "-c", "stdin:"]
    if os.geteuid() == 0:
        command = ["setpriv", "--reuid", "xray", "--regid", "xray", "--clear-groups", "--no-new-privs",
                   "/usr/bin/" + command[0], *command[1:]]
    result = subprocess.run(command,
                            input=json.dumps(config), text=True, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=10)
    return result.returncode == 0


class Import:
    def __init__(self):
        self.nodes = []
        self.skipped = []
        self.tags = set()
        self.attempted = 0

    def add(self, node):
        tag = node["tag"]
        i = 1
        while tag in self.tags:
            tag = f"{node['tag']} {i}"
            i += 1
        node["tag"] = tag
        self.tags.add(tag)
        self.nodes.append(node)

    def candidate(self, make, name):
        self.attempted += 1
        if self.attempted > MAX_NODES:
            raise Rejected("too many subscription nodes")
        try:
            node = make()
            if not xray_accepts({"outbounds": node["outbounds"]}):
                raise Rejected("Xray rejected the node configuration")
            return node
        except Rejected as e:
            self.skipped.append((name, str(e)))
        except (ValueError, KeyError, TypeError, AttributeError, IndexError, subprocess.TimeoutExpired):
            self.skipped.append((name, "invalid node fields"))
        return None

    def native_config(self, value):
        raw = value.get("outbounds") or []
        if not isinstance(raw, list):
            raise Rejected("outbounds must be an array")
        raw = [o for o in raw if isinstance(o, dict) and str(o.get("protocol", "")).lower() not in HELPERS]
        routing = obj(value.get("routing") or {})
        groups = routing.get("balancers") or []
        entries = []
        for o in raw:
            old_tag = o.get("tag") if isinstance(o.get("tag"), str) else ""
            name = label(value.get("remarks") if not groups else o.get("remarks"), label(old_tag))
            if not groups and len(raw) > 1:
                name = label(o.get("remarks"), label(old_tag, name))
            if (node := self.candidate(lambda: native(o, name), name)) is not None:
                entries.append((old_tag, node))
        if not groups:
            for _, n in entries:
                self.add(n)
            return
        for g in groups:
            if not isinstance(g, dict):
                continue
            name = label(value.get("remarks"), label(g.get("tag"), "Auto Selector"))
            if len(groups) > 1:
                name = label(f"{name} · {label(g.get('tag'))}")
            prefixes = g.get("selector")
            if not isinstance(prefixes, list) or not all(isinstance(s, str) and s for s in prefixes):
                self.skipped.append((name, "invalid balancer selector"))
                continue
            selected = [(t, n) for t, n in entries if any(t.startswith(s) for s in prefixes)]
            strategy = obj(g.get("strategy") or {}).get("type") or "random"
            if not selected or strategy not in ("leastLoad", "leastPing", "random", "roundRobin"):
                self.skipped.append((name, "empty or unsupported balancer"))
                continue
            fallback = next((n for t, n in entries if t == g.get("fallbackTag")), None)
            member = [dict(n["outbounds"][0], tag=f"ii-member-{i}") for i, (_, n) in enumerate(selected)]
            balancer = {"tag": "proxy", "selector": ["ii-member-"], "strategy": {"type": strategy}, "fallbackTag": "block"}
            if strategy == "leastLoad" and isinstance(g["strategy"].get("settings"), dict):
                balancer["strategy"]["settings"] = take(g["strategy"]["settings"], "expected baselines tolerance costs")
                # Costs refer to the old tags, which are private to the provider config.
                for cost in balancer["strategy"]["settings"].pop("costs", []):
                    # Do not evaluate provider regexes in Python (unbounded
                    # backtracking). Plain prefix costs can be remapped.
                    if not isinstance(cost, dict) or not isinstance(cost.get("match"), str) or cost.get("regexp"):
                        continue
                    for i, (t, _) in enumerate(selected):
                        if t.startswith(cost["match"]):
                            balancer["strategy"]["settings"].setdefault("costs", []).append(
                                {"match": f"^ii-member-{i}$", "regexp": True, "value": cost.get("value", 0)})
            if fallback:
                member.append(dict(fallback["outbounds"][0], tag="ii-fallback"))
                balancer["fallbackTag"] = "ii-fallback"
            node = {"tag": name, "base": "Auto Selector", "outbounds": member, "balancer": balancer,
                    "insecure": any(n["insecure"] for _, n in selected) or bool(fallback and fallback["insecure"])}
            if strategy in ("leastLoad", "leastPing"):
                burst = strategy == "leastLoad" or "burstObservatory" in value
                key = "burstObservatory" if burst else "observatory"
                obs = obj(value.get(key) or {})
                node[key] = {"subjectSelector": ["ii-member-"]}
                if burst:
                    ping = take(obj(obs.get("pingConfig") or {}), "interval sampling timeout")
                    node[key]["pingConfig"] = {"destination": PROBE, "interval": "3m", **ping}
                else:
                    node[key].update(probeURL=PROBE, probeInterval=obs.get("probeInterval") or "3m")
            self.add(node)

    def json_value(self, value):
        if isinstance(value, list):
            for entry in value:
                self.json_value(entry)
        elif isinstance(value, dict):
            if "outbounds" in value:
                self.native_config(value)
            elif "protocol" in value:
                self.native_config({"outbounds": [value]})
            elif "version" in value and isinstance(value.get("servers"), list):
                for entry in value["servers"]:
                    self.sip008(entry)

    def sip008(self, entry):
        if not isinstance(entry, dict):
            return
        name = label(entry.get("remarks") or entry.get("name"), label(entry.get("server")))
        node = self.candidate(lambda: native({"protocol": "shadowsocks", "settings": entry}, name), name)
        if node:
            self.add(node)

    def text(self, data, unwrap=True):
        data = data.strip()
        if unwrap and len(data) >= 8 and re.fullmatch(r"[A-Za-z0-9+/_=\-\s]+", data):
            try:
                decoded = b64(data)
            except (ValueError, UnicodeError):
                decoded = ""
            if "://" in decoded or decoded.lstrip().startswith(("[", "{")):
                return self.text(decoded, False)
        decoder = json.JSONDecoder()
        while data:
            if data[0] in "[{":
                try:
                    value, end = decoder.raw_decode(data)
                except ValueError:
                    pass
                else:
                    self.json_value(value)
                    data = data[end:].lstrip()
                    continue
            line, _, data = data.partition("\n")
            line, data = line.strip(), data.lstrip()
            if line.startswith("json://"):
                try:
                    self.json_value(json.loads(b64(line.split("#", 1)[-1] if "#" in line else line[7:])))
                except (ValueError, UnicodeError):
                    self.skipped.append(("JSON node", "invalid encoded JSON"))
            elif re.match(r"^[a-z][a-z0-9+.-]*://", line, re.I) and not re.search(r"://(?:auto)?routing/|://onadd/", line):
                name = label(unquote(line.partition("#")[2]))
                if (node := self.candidate(lambda: share(line), name)) is not None:
                    self.add(node)


def main():
    if len(sys.argv) != 3:
        return 2
    try:
        with open(sys.argv[2], "rb") as f:
            data = f.read(MAX_BODY + 1)
        if len(data) > MAX_BODY:
            raise Rejected("subscription is too large")
        result = Import()
        result.text(data.decode("utf-8-sig"))
        for tag, why in result.skipped:
            print(f"SKIPPED:{tag}\t{why}")
        if not result.nodes:
            raise Rejected("subscription contains no usable Xray nodes")
        fd = os.open(sys.argv[1], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump({"profiles": result.nodes, "profile": result.nodes[0]["tag"]}, f, ensure_ascii=False)
    except Rejected as e:
        print(f"ERR:{e}")
        return 1
    except (OSError, ValueError, UnicodeError, RecursionError, TypeError, AttributeError, re.error, binascii.Error):
        print("ERR:Could not read or interpret the Xray subscription")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
