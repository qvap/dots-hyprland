#!/usr/bin/env bash
# Quickshell's dedicated Xray VPN. The first authorized subscription import
# provisions the new unit without starting it. `state` and `check` never
# provision it. The operator controls the cutover; we don't manage the old VPN.
set -u

unit=ii-vpn-xray.service
ks_unit=ii-vpn-xray-killswitch.service
etc=/etc/illogical-impulse/vpn-xray
sys_dir=/usr/local/lib/ii-vpn-xray
unit_dir=/etc/systemd/system
policy=/etc/polkit-1/rules.d/50-ii-vpn-xray.rules
run_dir=/run/ii-vpn-xray
legacy_view=/etc/illogical-impulse/vpn/view.json
user_paths() {
    legacy_state=${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/user/vpn
    state_dir=${legacy_state}-xray
    custom_file=${XDG_CONFIG_HOME:-$HOME/.config}/illogical-impulse/vpn/custom-xray.json
    sub_file=$state_dir/subscription
    provider_file=$state_dir/provider.json
    sub_hash=$state_dir/subscription.sha256
}
state_paths() {
    current=$etc/current
    view=$current/view.json
    ks_dropin=$unit_dir/$unit.d/kill-switch.conf
    dns_rules=$etc/dns.nft
    ks_rules=$etc/kill-switch.nft
    restart_mark=$run_dir/restarting
}
state_paths
tun=ii-xray
dns_port=10553
dns_table="inet ii_vpn_xray_dns"
ks_table="inet ii_vpn_xray_ks"
assets=/usr/share/xray
probe=https://cp.cloudflare.com/generate_204
files=(virtualprivatenetwork.sh sub_parser.py routing.py)
self=$(realpath "${BASH_SOURCE[0]}")
here=$(dirname "$self")
work="" candidate="" previous="" marked=""

err() { printf 'ERR:%s\n' "$*"; exit 1; }
need() {
    local tool
    for tool; do command -v "$tool" >/dev/null || err "Can't find dependency: $tool"; done
}
root_only() { [ "$(id -u)" = 0 ] || err "root only"; }

installed() { command -v xray >/dev/null; }
unit_load_state() { systemctl show -p LoadState --value "$unit" 2>/dev/null; }
managed() { [ "$(unit_load_state)" = loaded ]; }
require_setup() { managed || err "Import a subscription to prepare the Xray VPN service"; }
root_self() {
    local f
    for f in "${files[@]}"; do
        cmp -s "$here/$f" "$sys_dir/$f" || { printf '%s\n' "$self"; return; }
    done
    printf '%s\n' "$sys_dir/virtualprivatenetwork.sh"
}

# Do not stop or replace a legacy tunnel, its firewall, or the distribution's
# Xray service. The check is also in both units (boot and direct systemctl use).
guard_legacy() {
    local other st
    for other in sing-box.service xray.service ii-vpn-killswitch.service; do
        st=$(systemctl show -p ActiveState --value "$other" 2>/dev/null) || err "Cannot check other VPN units"
        case $st in inactive | failed) ;; *) err "Another VPN unit must be released before Xray cutover: $other" ;; esac
    done
}

guard_start() {
    guard_legacy
    if ks_on && ! systemctl is-active -q "$ks_unit"; then err "Xray kill switch is not active"; fi
}

hash_of() { [ ! -f "$1" ] || sha256sum <"$1" | cut -c1-64; }
ks_on() { [ -e "$ks_dropin" ]; }
proc_start() {
    local s
    s=$(<"/proc/$1/stat") || return 1
    # shellcheck disable=SC2086 # kernel's fields after the command name
    set -- ${s##*) }
    printf '%s\n' "${20:-}"
}
restarting() {
    local pid start
    [ -r "$restart_mark" ] && read -r pid start <"$restart_mark" &&
        [[ $pid =~ ^[0-9]+$ && -n $start && $(proc_start "$pid" 2>/dev/null) = "$start" ]]
}

state() {
    local have=false setup=false enabled=false online=false sub=false ks=false block=false restart=false pw=false st=inactive v='{}'
    installed && have=true
    if managed; then
        setup=true
        st=$(systemctl show -p ActiveState --value "$unit" 2>/dev/null)
        [ "$(systemctl is-enabled "$unit" 2>/dev/null)" = enabled ] && enabled=true
        if [ "$st" = active ] && [ "$(probe_status)" = 204 ]; then online=true; fi
        [ "$(root_self)" = "$sys_dir/virtualprivatenetwork.sh" ] && pw=true
    fi
    if [ -s "$sub_file" ] || { [ ! -e "$state_dir/no-legacy-subscription" ] && [ -s "$legacy_state/subscription" ]; }; then sub=true; fi
    ks_on && ks=true
    if [ "$st" != active ] && systemctl is-active -q "$ks_unit"; then block=true; fi
    restarting && restart=true
    if [ -r "$view" ]; then v=$(jq -c . "$view" 2>/dev/null) || v='{}'; fi
    jq -nc --argjson v "$v" --arg unit "$st" --argjson installed "$have" --argjson managed "$setup" \
        --argjson enabled "$enabled" --argjson online "$online" --argjson subscription "$sub" \
        --argjson killswitch "$ks" --argjson blocking "$block" --argjson restarting "$restart" \
        --argjson passwordless "$pw" --arg h "$(hash_of "$custom_file")" \
        '{ installed: $installed, managed: $managed, unit: $unit, enabled: $enabled, online: $online,
           subscription: $subscription, killswitch: $killswitch, blocking: $blocking, restarting: $restarting,
           profile: ($v.profile // ""), profiles: ($v.profiles // []), routing: ($v.routing // {}),
           customPending: ($h != ($v.customHash // "")), passwordless: $passwordless }'
}

probe_status() {
    curl -q --noproxy '*' -4 -s -o /dev/null --connect-timeout 1 -m 2 -w '%{http_code}' "$probe"
}
ping_vpn() {
    local r
    systemctl is-active -q "$unit" || err "Xray VPN is not running"
    r=$(curl -q --noproxy '*' -4 -s -o /dev/null --connect-timeout 3 -m 6 -w '%{http_code} %{time_total}' "$probe") || err "timeout"
    [[ $r = '204 '* ]] || err "probe did not return HTTP 204"
    printf 'OK:%s\n' "$(awk '{printf "%d", $2 * 1000}' <<<"$r")"
}

cleanup() {
    # Only these private mktemp directories, never a path from a request.
    if [[ -n $candidate && $candidate = "$etc"/gen.* && $(readlink "$current") != "${candidate##*/}" ]]; then
        rm -rf -- "$candidate"
    fi
    [ -z "$marked" ] || rm -f -- "$restart_mark"
    [[ -z $work || $work != "${TMPDIR:-/tmp}"/ii-vpn-xray.* ]] || rm -rf -- "$work"
}

workdir() {
    umask 077
    work=$(mktemp -d "${TMPDIR:-/tmp}/ii-vpn-xray.XXXXXXXX") || err "mktemp"
    trap cleanup EXIT
}

root_op() {
    root_only
    [ "${1:-}" = first-import ] || require_setup
    workdir
    mkdir -p -m 755 "$run_dir" || err "cannot create operation directory"
    exec 9>"$run_dir/lock"
    flock -w 30 9 || err "another VPN operation is running"
    local m
    m=$(mktemp "$run_dir/.mark.XXXXXX") && printf '%s %s\n' "$BASHPID" "$(proc_start "$BASHPID")" >"$m" &&
        chmod 644 "$m" && mv -fT -- "$m" "$restart_mark" || err "cannot mark operation"
    marked=1
}

# Root only: regular files owned by the requesting user. Never follow a final
# symlink, block on a FIFO, or let a user prescribe an unbounded root read.
copy_input() {
    python3 -I - "$1" "$2" "${PKEXEC_UID:-0}" "$3" <<'PY'
import os, stat, sys
src, dst, uid, limit = sys.argv[1:]
try:
    with os.fdopen(os.open(src, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW), "rb") as f:
        st = os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_uid != int(uid):
            sys.exit(1)
        data = f.read(int(limit) + 1)
        if len(data) > int(limit):
            sys.exit(1)
    with open(dst, "wb") as f:
        f.write(data)
except OSError:
    sys.exit(1)
PY
}

new_generation() {
    candidate=$(mktemp -d "$etc/gen.XXXXXXXX") || err "cannot stage Xray configuration"
}

switch_generation() {
    local target=$1
    [[ $target =~ ^gen\.[a-zA-Z0-9]{8}$ && -d $etc/$target ]] || return 1
    # Both sides of the rename are on the config filesystem, not in TMPDIR.
    ln -s -- "$target" "$candidate/.current" && mv -fT -- "$candidate/.current" "$current"
}

stays_up() {
    local i
    for i in 1 2 3 4 5; do
        sleep .2
        systemctl is-active -q "$unit" || return 1
    done
}

compose_config() {
    local dir=$1 overlay=""
    [ ! -f "$dir/overlay.json" ] || overlay=$dir/overlay.json
    python3 -I "$here/routing.py" compose "$dir/base.json" "$dir/routing.json" "$overlay" \
        "$dir/config.json" "$dir/view.json" || exit 1
    # Errors from core may include the provider's raw passwords/UUIDs.
    validate_xray <"$dir/config.json" >/dev/null 2>&1 ||
        err "Xray rejected the configuration; check installed GeoIP/GeoSite assets and the overlay"
}

publish() {
    local st
    chgrp xray "$candidate/config.json" && chmod 640 "$candidate/config.json" &&
        chmod 644 "$candidate/view.json" && chmod 755 "$candidate" || err "cannot set configuration permissions"
    st=$(systemctl show -p ActiveState --value "$unit") || err "cannot read Xray service state"
    previous=$(readlink "$current") || previous=""
    case $st in
        active) [[ $previous =~ ^gen\.[a-zA-Z0-9]{8}$ && -s $etc/$previous/config.json ]] || err "no previous configuration to roll back to" ;;
        inactive | failed) ;;
        *) err "Xray is transitioning; retry after it settles" ;;
    esac
    switch_generation "${candidate##*/}" || err "could not publish configuration"
    if [ "$st" = active ]; then
        if ! systemctl restart "$unit" || ! stays_up; then
            switch_generation "$previous" || err "Xray restart failed and the previous configuration could not be restored"
            systemctl restart "$unit" && stays_up || err "Previous Xray configuration restored, but the service did not recover"
            err "Xray did not start with the new configuration; previous configuration restored"
        fi
    else
        echo 'UNCHECKED:Xray is not running: applies on its next start'
    fi
    if [[ $previous =~ ^gen\.[a-zA-Z0-9]{8}$ && $previous != "${candidate##*/}" ]]; then
        rm -rf -- "$etc/$previous"
    fi
    echo OK:applied
}

validate_xray() {
    XRAY_LOCATION_ASSET="$assets" setpriv --reuid xray --regid xray --clear-groups --no-new-privs \
        /usr/bin/xray run -test -format json -c stdin:
}

stage_subscription() {
    root_op first-import
    local keep prepared=$work/prepared
    mkdir "$prepared" || err "cannot prepare Xray configuration"
    copy_input "$1" "$work/raw" 16777216 && copy_input "$2" "$prepared/routing.json" 131072 || err "cannot read subscription input"
    XRAY_LOCATION_ASSET="$assets" python3 -I "$here/sub_parser.py" "$work/base.json" "$work/raw" || exit 1
    keep=$(jq -r '.profile // ""' "$view" 2>/dev/null) || keep=$(jq -r '.profile // ""' "$legacy_view" 2>/dev/null) || keep=""
    jq --arg keep "$keep" 'if any(.profiles[]; .tag == $keep) then .profile = $keep else . end' \
        "$work/base.json" >"$prepared/base.json" || err "bad profile catalogue"
    if [ -f "$current/overlay.json" ]; then cp -- "$current/overlay.json" "$prepared/overlay.json" || err "cannot keep the overlay"; fi
    compose_config "$prepared"
    # Reuse the import's authorization and lock. Do not provision for invalid
    # configs, start anything, or override a masked/broken unit.
    case $(unit_load_state) in
        loaded) ;;
        not-found) setup; require_setup ;;
        *) err "Xray VPN unit is unavailable; check its systemd load state" ;;
    esac
    new_generation
    cp -- "$prepared/"*.json "$candidate/" || err "cannot stage validated Xray configuration"
    publish
}

select_profile() {
    root_op
    [ -s "$current/base.json" ] || err "import a subscription first"
    new_generation
    jq -e --arg t "$1" 'select(any(.profiles[]; .tag == $t)) | .profile = $t' "$current/base.json" >"$candidate/base.json" || err "unknown subscription node"
    cp -- "$current/routing.json" "$candidate/routing.json" || err "cannot keep routing"
    if [ -f "$current/overlay.json" ]; then cp -- "$current/overlay.json" "$candidate/overlay.json" || err "cannot keep the overlay"; fi
    compose_config "$candidate"
    publish
}

stage_routing() {
    root_op
    [ -s "$current/base.json" ] || err "import a subscription first"
    new_generation
    cp -- "$current/base.json" "$candidate/base.json" || err "cannot keep the catalogue"
    printf '%s\n' "$1" >"$candidate/routing.json" || err "cannot stage routing"
    if [ "$2" = _reroute ]; then
        if [ -f "$current/overlay.json" ]; then cp -- "$current/overlay.json" "$candidate/overlay.json" || err "cannot keep the overlay"; fi
    elif [ -n "$3" ]; then
        copy_input "$3" "$candidate/overlay.json" 1048576 || err "cannot read Xray overlay"
    fi
    compose_config "$candidate"
    publish
}

download() {
    local url=$1 kind=$2 esc extra="" h model version
    case $url in http://* | https://*) ;; *) err "not an http(s) URL" ;; esac
    [[ $url != *[[:space:][:cntrl:]]* ]] || err "invalid URL"
    esc=${url//\\/\\\\}
    esc=${esc//\"/\\\"}
    if [ "$kind" = subscription ] && [ "${II_VPN_HWID:-}" = 1 ]; then
        h=$({ cat /etc/machine-id 2>/dev/null || hostname; } | sed 's/^/ii-vpn-hwid|/' | sha256sum | cut -c1-32)
        h=${h^^}
        safe() { printf '%s' "$1" | tr -cd 'A-Za-z0-9 ._()/:+-' | cut -c1-80; }
        model=$(cat /sys/class/dmi/id/product_name 2>/dev/null)
        version=$( (. /etc/os-release 2>/dev/null && echo "${VERSION_ID:-${BUILD_ID:-}}") )
        extra=$(printf 'header = "x-hwid: %s-%s-%s-%s-%s"\nheader = "x-device-os: Linux"\nheader = "x-ver-os: %s"\nheader = "x-device-model: %s"\n' \
            "${h:0:8}" "${h:8:4}" "${h:12:4}" "${h:16:4}" "${h:20:12}" "$(safe "${version:-$(uname -r)}")" "$(safe "${model:-PC}")")
    fi
    # Subscription tokens go through curl's stdin, not argv or output.
    printf 'url = "%s"\n%s\n' "$esc" "$extra" | curl -q -4 -sfL --proto '=https,http' --proto-redir '=https' -m 20 \
        --max-filesize "${3:-16777216}" -A Happ/1.0 -K - -D "$work/$kind.headers" -o "$work/$kind" || return 1
    [ -s "$work/$kind" ]
}

subscription_url() {
    if [ -s "$sub_file" ]; then
        printf '%s\n' "$(<"$sub_file")"
    elif [ ! -e "$state_dir/no-legacy-subscription" ] && [ -s "$legacy_state/subscription" ]; then
        printf '%s\n' "$(<"$legacy_state/subscription")"
    fi
}

save_user() {
    local tmp
    mkdir -p -m 700 "$state_dir" || return 1
    tmp=$(mktemp "$state_dir/.new.XXXXXXXX") || return 1
    if ! cp -- "$1" "$tmp" || ! mv -fT -- "$tmp" "$2"; then rm -f -- "$tmp"; return 1; fi
}

subscription() {
    local mode=$1 url=$2 remote settings new
    [ -n "$url" ] || err "Subscription URL is not configured"
    workdir
    download "$url" subscription || err "Failed to download subscription"
    remote=$(python3 -I "$here/sub_meta.py" routing-url "$work/subscription.headers" "$work/subscription" 2>/dev/null) || remote=""
    if [[ $remote = https://* && $remote != *[[:space:][:cntrl:]]* ]]; then
        download "$remote" routing-profile 2097152 || : >"$work/routing-profile"
    fi
    python3 -I "$here/sub_meta.py" meta "$work/subscription.headers" "$work/subscription" "$work/routing-profile" \
        >"$work/provider" 2>/dev/null || echo '{}' >"$work/provider"
    hash_of "$work/subscription" >"$work/hash"
    if [ "$mode" = check ]; then
        save_user "$work/provider" "$provider_file" || err "cannot save provider information"
        if [ -s "$sub_hash" ] && cmp -s "$work/hash" "$sub_hash"; then echo OK:same; else echo OK:changed; fi
        return
    fi
    settings=${II_VPN_ROUTING:-$(jq -c '.routing // {}' "$view" 2>/dev/null || echo '{}')}
    jq -ec --argjson r "$settings" '$r + {provider: (.routing // {})}' "$work/provider" >"$work/routing" || err "invalid routing settings"
    pkexec "$(root_self)" _apply "$work/subscription" "$work/routing" || exit
    new=$(jq -r '.newUrl // ""' "$work/provider")
    if [[ $new = @* ]]; then
        new=$(printf '%s' "$url" | sed -E "s#^(https?://)([^/@]*@)?[^/:]+#\\1\\2${new:1}#")
    fi
    if [[ $new = https://* && $new != *[[:space:][:cntrl:]]* ]]; then url=$new; fi
    printf '%s\n' "$url" >"$work/url"
    save_user "$work/url" "$sub_file" && save_user "$work/provider" "$provider_file" && save_user "$work/hash" "$sub_hash" ||
        err "applied, but could not save subscription metadata"
}

write_network_rules() {
    local uid
    uid=$(id -u xray) || return 1
    cat >"$dns_rules" <<EOF
destroy table $dns_table
table $dns_table {
    chain output {
        type nat hook output priority dstnat; policy accept;
        meta skuid != $uid meta l4proto { tcp, udp } th dport 53 redirect to :$dns_port
    }
}
EOF
    cat >"$ks_rules" <<EOF
destroy table $ks_table
table $ks_table {
    chain output {
        type filter hook output priority filter; policy accept;
        oifname { "lo", "$tun" } accept
        meta skuid $uid accept
        meta l4proto { tcp, udp } th dport { 53, 853 } reject
        ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 } accept
        ip6 daddr { fc00::/7, fe80::/10, ff00::/8 } accept
        meta l4proto tcp reject with tcp reset
        reject with icmpx admin-prohibited
    }
}
EOF
    chmod 644 "$dns_rules" "$ks_rules"
}

write_units() {
    cat >"$unit_dir/$unit" <<EOF
[Unit]
Description=illogical-impulse Xray VPN
Wants=network-online.target
After=network-online.target sing-box.service xray.service ii-vpn-killswitch.service
ConditionPathExists=$current/config.json

[Service]
Type=exec
User=xray
Group=xray
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW
NoNewPrivileges=true
Environment=XRAY_LOCATION_ASSET=$assets
ExecStartPre=$sys_dir/virtualprivatenetwork.sh _guard-start
ExecStart=/usr/bin/xray run -c $current/config.json
ExecStartPost=+$sys_dir/virtualprivatenetwork.sh _dns-up
ExecStopPost=+/usr/bin/nft destroy table $dns_table
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
    cat >"$unit_dir/$ks_unit" <<EOF
[Unit]
Description=illogical-impulse Xray VPN kill switch
After=sing-box.service xray.service ii-vpn-killswitch.service
Before=$unit

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStartPre=$sys_dir/virtualprivatenetwork.sh _guard
ExecStart=/usr/bin/nft -f $ks_rules
ExecStop=/usr/bin/nft destroy table $ks_table
EOF
}

write_policy() {
    local user=$1
    [[ $user =~ ^[a-zA-Z0-9_.-]+$ ]] || err "invalid polkit user"
    cat >"$policy" <<EOF
polkit.addRule(function(action, subject) {
    if (subject.user != "$user" || !subject.local || !subject.active)
        return polkit.Result.NOT_HANDLED;
    if (action.id == "org.freedesktop.systemd1.manage-units" &&
        ["$unit", "$ks_unit"].indexOf(action.lookup("unit")) >= 0 &&
        ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0)
        return polkit.Result.YES;
    if (action.id == "org.freedesktop.policykit.exec" &&
        action.lookup("program") == "$sys_dir/virtualprivatenetwork.sh" &&
        /^\S+ (_select|_reroute) /.test(action.lookup("command_line") || ""))
        return polkit.Result.YES;
    return polkit.Result.NOT_HANDLED;
});
EOF
    chmod 644 "$policy"
}

setup() {
    if [ "$(id -u)" != 0 ]; then exec pkexec "$self" setup "$(id -un)"; fi
    need xray nft ip python3 jq systemctl setpriv
    id -u xray >/dev/null 2>&1 && getent group xray >/dev/null || err "install the Xray package user and group first"
    local f user=${1:-}
    if [ -n "${PKEXEC_UID:-}" ]; then user=$(id -nu "$PKEXEC_UID") || err "unknown polkit caller"; fi
    [ -n "$user" ] || err "usage: setup <local user>"
    install -d -m 755 "$sys_dir" "$etc" "$(dirname "$policy")" || err "cannot create Xray service directories"
    if [ "$here" != "$sys_dir" ]; then
        for f in "${files[@]}"; do install -m 755 "$here/$f" "$sys_dir/$f" || err "cannot install VPN helper"; done
    fi
    write_network_rules && write_units && write_policy "$user" && systemctl daemon-reload || err "Xray setup failed"
    echo 'OK:Xray VPN prepared (not started)'
}

dns_up() {
    root_only
    local i
    for i in {1..25}; do
        if ip -4 route show dev "$tun" 2>/dev/null | grep -Eq '^0\.0\.0\.0/1( |$)' &&
            ip -6 route show dev "$tun" 2>/dev/null | grep -Eq '^8000::/1( |$)'; then
            nft -f "$dns_rules" || err "DNS interception failed"
            return 0
        fi
        sleep .2
    done
    err "Xray TUN routes did not appear"
}

stop_vpn() {
    systemctl stop "$unit" || err "Xray stop failed"
    if systemctl is-active -q "$ks_unit"; then systemctl stop "$ks_unit" || err "kill switch stop failed"; fi
}

set_killswitch() {
    root_op
    case $1 in
        on)
            install -d -m 755 "$(dirname "$ks_dropin")" || err "cannot prepare kill switch"
            # A failed switch prevents start via _guard-start; stopping the
            # switch deliberately must not stop an already running tunnel.
            printf '[Unit]\nWants=%s\nAfter=%s\n' "$ks_unit" "$ks_unit" >"$work/ks"
            install -m 644 "$work/ks" "$ks_dropin" && systemctl daemon-reload || err "cannot prepare kill switch"
            if systemctl is-active -q "$unit"; then
                if ! systemctl start "$ks_unit"; then
                    rm -f -- "$ks_dropin"
                    systemctl daemon-reload
                    err "kill switch failed to start"
                fi
            fi
            ;;
        off)
            systemctl stop "$ks_unit" && rm -f -- "$ks_dropin" && systemctl daemon-reload || err "cannot remove kill switch"
            ;;
        *) err "usage: killswitch on|off" ;;
    esac
    echo OK:killswitch
}

remove_subscription() {
    root_op
    stop_vpn
    local old
    old=$(readlink "$current") || old=""
    rm -f -- "$current" || err "cannot remove Xray configuration"
    if [[ $old =~ ^gen\.[a-zA-Z0-9]{8}$ ]]; then rm -rf -- "$etc/$old"; fi
}

main() {
    local op=${1:-help} url overlay=""
    # systemd hooks have no user state and may run without HOME.
    case $op in
        state | subscribe | update | check | apply | unsubscribe | edit) user_paths ;;
    esac
    case $op in
        state) need jq; state ;;
        _guard) guard_legacy ;;
        _guard-start) guard_start ;;
        _dns-up) dns_up ;;
        setup) setup "${2:-}" ;;
        start | restart | enable | disable)
            require_setup
            if [[ $op != disable ]]; then
                [ -r "$view" ] || err "import a subscription first"
                guard_legacy
            fi
            systemctl "$op" "$unit" || err "Xray $op failed" ;;
        stop) require_setup; stop_vpn ;;
        select | killswitch)
            require_setup; need pkexec
            exec pkexec "$(root_self)" "_$op" "${2:-}" ;;
        subscribe | update)
            need xray jq curl python3 pkexec
            if [ "$op" = update ]; then url=$(subscription_url); else url=${II_VPN_URL:-${2:-}}; fi
            unset II_VPN_URL
            subscription "$op" "$url" ;;
        check)
            need jq curl python3
            [ -s "$sub_file" ] || err "Import the subscription into Xray first"
            subscription check "$(<"$sub_file")" ;;
        apply)
            require_setup; need jq pkexec
            [ -r "$view" ] || err "import a subscription first"
            if [ "$(hash_of "$custom_file")" = "$(jq -r '.customHash // ""' "$view")" ]; then
                exec pkexec "$(root_self)" _reroute "${2:-{\}}"
            fi
            [ ! -e "$custom_file" ] || overlay=$custom_file
            exec pkexec "$(root_self)" _routing "${2:-{\}}" "$overlay" ;;
        unsubscribe)
            require_setup; need pkexec
            pkexec "$(root_self)" _unsubscribe || exit
            mkdir -p -m 700 "$state_dir" && touch "$state_dir/no-legacy-subscription" &&
                rm -f -- "$sub_file" "$provider_file" "$sub_hash" || err "cannot remove Xray subscription metadata"
            echo OK:removed ;;
        edit)
            if [ ! -e "$custom_file" ]; then
                umask 077
                mkdir -p "$(dirname "$custom_file")" && printf '{"routing":{"rules":[]}}\n' >"$custom_file" || err "cannot create overlay"
            fi
            # shellcheck disable=SC2086 # editor may include flags
            exec ${VISUAL:-${EDITOR:-vi}} "$custom_file" ;;
        ping) ping_vpn ;;
        speedtest)
            systemctl is-active -q "$unit" || err "Xray VPN is not running"
            command -v speedtest-cli >/dev/null || { echo ERR_MISSING; exit 1; }
            speedtest-cli --simple 2>/dev/null || { echo ERR_FAILED; exit 1; } ;;
        _select) select_profile "${2:-}" ;;
        _apply) stage_subscription "${2:-}" "${3:-}" ;;
        _routing | _reroute) stage_routing "${2:-{\}}" "$op" "${3:-}" ;;
        _killswitch) set_killswitch "${2:-}" ;;
        _unsubscribe) remove_subscription ;;
        *) printf '%s\n' 'Commands: state, setup, start, stop, restart, enable, disable, subscribe, update, check, unsubscribe, select, apply, edit, killswitch, ping, speedtest'; return 2 ;;
    esac
}

if [[ ${BASH_SOURCE[0]} = "$0" ]]; then main "$@"; fi
