#!/bin/bash
set -Eeuo pipefail

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { log "FATAL: $*"; exit 1; }

WARP_START_TIMEOUT="${WARP_START_TIMEOUT:-30}"
WARP_CONNECT_TIMEOUT="${WARP_CONNECT_TIMEOUT:-60}"
warp_pid=""
gost_pid=""

shutdown() {
    trap - TERM INT
    if [[ -n "$gost_pid" ]]; then kill -TERM "$gost_pid" 2>/dev/null || true; fi
    if [[ -n "$warp_pid" ]]; then kill -TERM "$warp_pid" 2>/dev/null || true; fi
    wait || true
    exit 0
}
trap shutdown TERM INT

if [[ ! -e /dev/net/tun ]]; then
    mkdir -p /dev/net
    mknod /dev/net/tun c 10 200
    chmod 600 /dev/net/tun
fi

install -d -m 0777 /run/dbus
rm -f /run/dbus/pid
dbus-daemon --config-file=/usr/share/dbus-1/system.conf

warp-svc --accept-tos &
warp_pid=$!
echo "$warp_pid" > /run/warp-svc.pid

deadline=$((SECONDS + WARP_START_TIMEOUT))
until warp-cli --accept-tos status >/dev/null 2>&1; do
    kill -0 "$warp_pid" 2>/dev/null || die "warp-svc exited during startup"
    (( SECONDS < deadline )) || die "warp-svc not ready within ${WARP_START_TIMEOUT}s"
    sleep 1
done
log "warp-svc is ready"

if [[ ! -f /var/lib/cloudflare-warp/reg.json ]]; then
    if [[ ! -f /var/lib/cloudflare-warp/mdm.xml || -n "${REGISTER_WHEN_MDM_EXISTS:-}" ]]; then
        warp-cli --accept-tos registration new
        log "WARP client registered"
        if [[ -n "${WARP_LICENSE_KEY:-}" ]]; then
            warp-cli --accept-tos registration license "$WARP_LICENSE_KEY"
            log "WARP license applied"
        fi
    fi
fi

if [[ -n "${WARP_MODE:-}" ]]; then
    warp-cli --accept-tos mode "$WARP_MODE"
    log "Mode set to ${WARP_MODE}"
fi

if [[ -n "${WARP_TUNNEL_PROTOCOL:-}" ]]; then
    warp-cli --accept-tos tunnel protocol set "$WARP_TUNNEL_PROTOCOL"
    log "Tunnel protocol set to ${WARP_TUNNEL_PROTOCOL}"
fi

if [[ -n "${WARP_CUSTOM_ENDPOINT:-}" ]]; then
    if warp-cli --accept-tos tunnel endpoint set "$WARP_CUSTOM_ENDPOINT"; then
        log "Custom endpoint set to ${WARP_CUSTOM_ENDPOINT}"
    else
        log "WARN: failed to set custom endpoint ${WARP_CUSTOM_ENDPOINT}, using automatic selection"
    fi
fi

warp-cli --accept-tos disconnect || true
warp-cli --accept-tos connect

if [[ -z "${DEBUG_ENABLE_QLOG:-}" ]]; then
    warp-cli --accept-tos debug qlog disable || log "WARN: failed to disable qlog"
else
    warp-cli --accept-tos debug qlog enable || log "WARN: failed to enable qlog"
fi

if [[ -n "${WARP_ENABLE_NAT:-}" ]]; then
    log "NAT mode: switching to warp mode"
    warp-cli --accept-tos mode warp
    warp-cli --accept-tos connect
    nft add table ip nat
    nft add chain ip nat WARP_NAT '{ type nat hook postrouting priority 100; }'
    nft add rule ip nat WARP_NAT oifname "CloudflareWARP" masquerade
    nft add table ip mangle
    nft add chain ip mangle forward '{ type filter hook forward priority mangle; }'
    nft add rule ip mangle forward tcp flags syn tcp option maxseg size set rt mtu
    nft add table ip6 nat
    nft add chain ip6 nat WARP_NAT '{ type nat hook postrouting priority 100; }'
    nft add rule ip6 nat WARP_NAT oifname "CloudflareWARP" masquerade
    nft add table ip6 mangle
    nft add chain ip6 mangle forward '{ type filter hook forward priority mangle; }'
    nft add rule ip6 mangle forward tcp flags syn tcp option maxseg size set rt mtu
fi

deadline=$((SECONDS + WARP_CONNECT_TIMEOUT))
until warp-cli --accept-tos status 2>/dev/null | grep -qw Connected; do
    kill -0 "$warp_pid" 2>/dev/null || die "warp-svc exited while connecting"
    if (( SECONDS >= deadline )); then
        log "WARN: WARP not connected within ${WARP_CONNECT_TIMEOUT}s, continuing; healthcheck reports status"
        break
    fi
    sleep 2
done
log "WARP status: $(warp-cli --accept-tos status 2>/dev/null || true)"

read -r -a gost_args <<< "${GOST_ARGS:--L :1080}"
if [[ -n "${GOST_AS_ROOT:-}" ]]; then
    gost "${gost_args[@]}" &
else
    setpriv --reuid=65534 --regid=65534 --clear-groups gost "${gost_args[@]}" &
fi
gost_pid=$!
log "gost started"

rc=0
wait -n "$warp_pid" "$gost_pid" || rc=$?
log "Child process exited (code ${rc}), shutting down"
kill -TERM "$warp_pid" "$gost_pid" 2>/dev/null || true
wait || true
exit "$rc"
