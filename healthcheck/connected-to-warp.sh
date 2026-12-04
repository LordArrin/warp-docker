#!/bin/bash
set -euo pipefail
curl -fsS --max-time 8 https://cloudflare.com/cdn-cgi/trace | grep -qE 'warp=(on|plus)'
