#!/usr/bin/env bash
# DESC: Fetch playlist and track metadata into the ytplm database
# TAGS: bash, yt-dlp, jq, sqlite, metadata, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/lib/config.sh"
source "$SCRIPT_DIR/lib/bootstrap.sh"
source "$SCRIPT_DIR/lib/common.sh"
source "$SCRIPT_DIR/lib/metadata.sh"

get_metadata_main "$@"
