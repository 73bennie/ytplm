#!/usr/bin/env bash
# DESC: Download UI and selection helpers for ytplm
# TAGS: bash, ui, prompts, download, ytplm

: <<'DOC'
Download UI helpers for ytplm.

Responsibilities:
- validate download-time dependencies
- prompt for playlist selection
- present available playlists to the user
DOC

validate_download_dependencies() {
    local missing=0

    if ! command -v sqlite3 >/dev/null 2>&1; then
        log_error "Required command not found: sqlite3"
        missing=1
    fi

    if ! command -v yt-dlp >/dev/null 2>&1; then
        log_error "Required command not found: yt-dlp"
        missing=1
    fi

    if ! command -v ffmpeg >/dev/null 2>&1; then
        log_error "Required command not found: ffmpeg"
        missing=1
    fi

    if ! command -v jq >/dev/null 2>&1; then
        log_error "Required command not found: jq"
        missing=1
    fi

    if ! command -v curl >/dev/null 2>&1; then
        log_error "Required command not found: curl"
        missing=1
    fi

    if [[ "$missing" -ne 0 ]]; then
        return "${EXIT_DEPENDENCY_MISSING:-3}"
    fi

    return 0
}

prompt_for_playlist_selection() {
    local -n _selected_ids_ref=$1
    local playlists
    local i=1
    local -A idx_to_id=()
    local -a playlist_ids=()
    local pid
    local artist
    local album
    local total
    local remaining
    local idx

    playlists="$(list_downloadable_playlists)"

    if [[ -z "$playlists" ]]; then
        echo -e "${RED}No playlists available for download.${RESET}"
        return 1
    fi

    echo -e "Available playlists:\n"
    while IFS='|' read -r pid artist album total remaining; do
        echo "$i) $artist - $album"
        idx_to_id[$i]="$pid"
        playlist_ids+=("$pid")
        ((i++))
    done <<< "$playlists"

    echo "0) Download ALL playlists"

    while true; do
        echo -ne "\nChoose playlist to download (number or press Enter to cancel): "
        read -r idx

        if [[ -z "$idx" ]]; then
            return 1
        elif [[ "$idx" == "0" ]]; then
            _selected_ids_ref=("${playlist_ids[@]}")
            return 0
        elif [[ -n "${idx_to_id[$idx]:-}" ]]; then
            _selected_ids_ref=("${idx_to_id[$idx]}")
            return 0
        else
            echo "Invalid choice."
        fi
    done
}
