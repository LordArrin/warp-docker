#!/bin/bash

set -e

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

bash "$DIR/connected-to-warp.sh"

if [ -n "$BETA_FIX_HOST_CONNECTIVITY" ]; then
    bash "$DIR/fix-host-connectivity.sh"
fi
