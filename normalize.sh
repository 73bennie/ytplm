#!/usr/bin/env bash
# DESC: Normalize inconsistent artist/album metadata within a playlist
# TAGS: bash, sqlite, metadata, normalize, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/lib/config.sh"
source "$SCRIPT_DIR/lib/bootstrap.sh"
source "$SCRIPT_DIR/lib/common.sh"
source "$SCRIPT_DIR/lib/normalize-lib.sh"

normalize_main "$@"
