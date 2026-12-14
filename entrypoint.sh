#!/bin/bash
set -Eeuo pipefail

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { log "FATAL: $*"; exit 1; }

WARP_START_TIMEOUT="${WARP_START_TIMEOUT:-30}"
WARP_CONNECT_TIMEOUT="${WARP_CONNECT_TIMEOUT:-60}"
WARP_WATCHDOG_INTERVAL="${WARP_WATCHDOG_INTERVAL:-15}"
WARP_RECONNECT_AFTER="${WARP_RECONNECT_AFTER:-60}"

warp_pid=""
gost_pid=""
dbus_pid=""
watchdog_pid=""

wcli() { warp-cli --accept-tos "$@"; }

shutdown() {
    local code="${1:-0}"
    trap - TERM INT
    local pid
    for pid in "$watchdog_pid" "$gost_pid" "$warp_pid" "$dbus_pid"; do
        if [[ -n "$pid" ]]; then kill -TERM "$pid" 2>/dev/null || true; fi
    done
    wait || true
    exit "$code"
}
trap 'shutdown 0' TERM INT

if [[ ! -e /dev/net/tun ]]; then
    mkdir -p /dev/net
    mknod /dev/net/tun c 10 200
    chmod 600 /dev/net/tun
fi

install -d -m 0755 /run/dbus
chown messagebus:messagebus /run/dbus 2>/dev/null || true
rm -f /run/dbus/pid /run/dbus/system_bus_socket
dbus-daemon --config-file=/usr/share/dbus-1/system.conf --nofork &
dbus_pid=$!

deadline=$((SECONDS + WARP_START_TIMEOUT))
until [[ -S /run/dbus/system_bus_socket || -S /var/run/dbus/system_bus_socket ]]; do
    kill -0 "$dbus_pid" 2>/dev/null || die "dbus-daemon exited during startup"
    (( SECONDS < deadline )) || die "dbus socket not ready within ${WARP_START_TIMEOUT}s"
    sleep 0.2
done

warp-svc --accept-tos &
warp_pid=$!
echo "$warp_pid" > /run/warp-svc.pid

deadline=$((SECONDS + WARP_START_TIMEOUT))
until wcli status >/dev/null 2>&1; do
    kill -0 "$warp_pid" 2>/dev/null || die "warp-svc exited during startup"
    (( SECONDS < deadline )) || die "warp-svc not ready within ${WARP_START_TIMEOUT}s"
    sleep 1
done
log "warp-svc is ready"

if [[ ! -f /var/lib/cloudflare-warp/reg.json && ! -f /var/lib/cloudflare-warp/mdm.xml ]]; then
    attempts=5
    delay=3
    for ((i = 1; i <= attempts; i++)); do
        if wcli registration new; then
            log "WARP client registered"
            break
        fi
        log "WARN: registration attempt ${i}/${attempts} failed"
        sleep "$delay"
        delay=$((delay * 2))
        if (( delay > 30 )); then delay=30; fi
    done
fi

if [[ -n "${WARP_LICENSE_KEY:-}" ]]; then
    if wcli registration show 2>/dev/null | grep -qi 'Unlimited'; then
        log "WARP+ license already active"
    elif wcli registration license "$WARP_LICENSE_KEY"; then
        log "WARP license applied"
    else
        log "WARN: failed to apply WARP license key"
    fi
fi

wcli disconnect || true
wcli connect

deadline=$((SECONDS + WARP_CONNECT_TIMEOUT))
until wcli status 2>/dev/null | grep -qw Connected; do
    kill -0 "$warp_pid" 2>/dev/null || die "warp-svc exited while connecting"
    if (( SECONDS >= deadline )); then
        log "WARN: WARP not connected within ${WARP_CONNECT_TIMEOUT}s, watchdog takes over"
        break
    fi
    sleep 2
done
log "WARP status: $(wcli status 2>/dev/null || true)"

read -r -a gost_args <<< "${GOST_ARGS:--L :1080?udp=true&notls=true}"
setpriv --reuid=65534 --regid=65534 --clear-groups --inh-caps=-all --no-new-privs gost "${gost_args[@]}" &
gost_pid=$!
log "gost started"

watchdog() {
    local down_since=0 fails=0
    while :; do
        sleep "$WARP_WATCHDOG_INTERVAL"
        if wcli status 2>/dev/null | grep -qw Connected; then
            down_since=0
            fails=0
            continue
        fi
        if (( down_since == 0 )); then
            down_since=$SECONDS
            continue
        fi
        if (( SECONDS - down_since < WARP_RECONNECT_AFTER )); then
            continue
        fi
        fails=$((fails + 1))
        log "WARN: WARP is not connected for $((SECONDS - down_since))s, reconnecting (attempt ${fails})"
        wcli disconnect >/dev/null 2>&1 || true
        wcli connect >/dev/null 2>&1 || true
        down_since=$SECONDS
    done
}

if (( WARP_WATCHDOG_INTERVAL > 0 )); then
    watchdog &
    watchdog_pid=$!
    log "WARP watchdog enabled"
fi

rc=0
wait -n || rc=$?
log "Child process exited (code ${rc}), shutting down"
shutdown "$rc"
