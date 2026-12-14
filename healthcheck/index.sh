#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -r /run/warp-svc.pid ]]; then
    kill -0 "$(cat /run/warp-svc.pid)"
fi
bash "$DIR/connected-to-warp.sh"