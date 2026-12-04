#!/bin/bash
set -euo pipefail

if ! ip -o link show | grep -q CloudflareWARP; then
    echo "[fix-host-connectivity] CloudflareWARP not started, skip."
    exit 0
fi

if ! nft list table inet cloudflare-warp >/dev/null 2>&1; then
    echo "[fix-host-connectivity] nft table inet cloudflare-warp not present, skip."
    exit 0
fi

declare -A seen
networks=()
while read -r ifname cidr; do
    if [[ "$ifname" == "lo" || "$ifname" == "CloudflareWARP" ]]; then
        continue
    fi
    addr="${cidr%/*}"
    prefix="${cidr#*/}"
    IFS=. read -r a b c d <<< "$addr"
    host=$(( (a << 24) | (b << 16) | (c << 8) | d ))
    if (( prefix == 0 )); then
        mask=0
    else
        mask=$(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
    fi
    net=$(( host & mask ))
    network="$(( (net >> 24) & 255 )).$(( (net >> 16) & 255 )).$(( (net >> 8) & 255 )).$(( net & 255 ))/${prefix}"
    if [[ -z "${seen[$network]:-}" ]]; then
        seen[$network]=1
        networks+=("$network")
    fi
done < <(ip -o -4 addr show scope global | awk '{print $2, $4}')

if (( ${#networks[@]} == 0 )); then
    echo "[fix-host-connectivity] WARNING: no networks found, abort."
    exit 0
fi

ruleset="$(nft list table inet cloudflare-warp)"
for network in "${networks[@]}"; do
    pattern="${network%/32}"
    if ! grep -q "saddr ${pattern} accept" <<< "$ruleset"; then
        echo "[fix-host-connectivity] Adding ${network} to input chain."
        nft add rule inet cloudflare-warp input ip saddr "$network" accept
    fi
    if ! grep -q "daddr ${pattern} accept" <<< "$ruleset"; then
        echo "[fix-host-connectivity] Adding ${network} to output chain."
        nft add rule inet cloudflare-warp output ip daddr "$network" accept
    fi
    if ! ip rule list | grep -q "${pattern} lookup main"; then
        echo "[fix-host-connectivity] Adding routing rule for ${network}."
        ip rule add to "$network" lookup main priority 10
    fi
done
