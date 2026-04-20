#!/usr/bin/env bash
# DESC: Fetch metadata from plist.txt, then download only normalized playlists
# TAGS: bash, yt-dlp, sqlite, download, metadata, normalize, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/lib/config.sh"
source "$SCRIPT_DIR/lib/bootstrap.sh"
source "$SCRIPT_DIR/lib/common.sh"
source "$SCRIPT_DIR/lib/metadata.sh"
source "$SCRIPT_DIR/lib/download-db.sh"
source "$SCRIPT_DIR/lib/download-tagging.sh"
source "$SCRIPT_DIR/lib/download-genre.sh"
source "$SCRIPT_DIR/lib/download-ui.sh"
source "$SCRIPT_DIR/lib/download-lib.sh"

fetch_and_download_ready_main() {
    ensure_environment || return $?
    validate_metadata_dependencies || return $?
    validate_download_dependencies || return $?

    echo -e "${CYAN}=== Fetch metadata from playlist file ===${RESET}"
    echo

    get_metadata_main -f "$PLAYLIST_FILE" || {
        log_error "Metadata fetch stage failed"
        return 1
    }

    echo
    echo -e "${CYAN}=== Download normalized playlists only ===${RESET}"
    echo

    download_main --all
}

fetch_and_download_ready_main "$@"
