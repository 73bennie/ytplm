#!/usr/bin/env bash
# DESC: Download and tag tracks from normalized ytplm metadata
# TAGS: bash, yt-dlp, ffmpeg, sqlite, download, tagging, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/lib/config.sh"
source "$SCRIPT_DIR/lib/bootstrap.sh"
source "$SCRIPT_DIR/lib/common.sh"
source "$SCRIPT_DIR/lib/download-db.sh"
source "$SCRIPT_DIR/lib/download-tagging.sh"
source "$SCRIPT_DIR/lib/download-genre.sh"
source "$SCRIPT_DIR/lib/download-ui.sh"
source "$SCRIPT_DIR/lib/download-lib.sh"

download_main "$@"
