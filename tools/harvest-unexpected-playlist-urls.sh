#!/usr/bin/env bash
# DESC: Harvest YouTube Music playlist URLs from unexpected artist directories
# TAGS: bash, ytplm, ffprobe, jq, sqlite, recovery

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

source "$PROJECT_ROOT/lib/config.sh"
source "$PROJECT_ROOT/lib/bootstrap.sh"
source "$PROJECT_ROOT/lib/common.sh"

INPUT_LOG="$PROJECT_ROOT/logs/unexpected-artist-paths.log"
OUTPUT_LOG="$PROJECT_ROOT/logs/unexpected-playlist-urls.log"
VERBOSE=0

usage() {
    cat <<EOF
Usage: harvest-unexpected-playlist-urls.sh [options]

Reads logs/unexpected-artist-paths.log, scans .opus files in each unexpected
artist directory, extracts playlist_id tags, and writes unique YouTube Music
playlist URLs to logs/unexpected-playlist-urls.log.

Options:
  -v, --verbose   Print discovered playlist IDs and paths while scanning
  -h, --help      Show this help
EOF
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "Missing required command: $1" >&2
        exit 1
    }
}

extract_playlist_id() {
    local file="$1"

    ffprobe -v quiet -print_format json -show_streams "$file" 2>/dev/null |
    jq -r '
        first(.streams[] | select(.codec_type=="audio") | .tags // {}) as $t
        | ($t.playlist_id // "")
    ' 2>/dev/null
}

main() {
    local dir
    local file
    local playlist_id
    local dir_count=0
    local file_count=0
    local found_count=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -v|--verbose)
                VERBOSE=1
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                echo "Unknown option: $1" >&2
                usage >&2
                exit 1
                ;;
        esac
    done

    ensure_environment || exit $?

    require_cmd ffprobe
    require_cmd jq
    require_cmd sort
    require_cmd awk
    require_cmd find
    require_cmd mktemp

    [[ -f "$INPUT_LOG" ]] || {
        echo "Input log not found: $INPUT_LOG" >&2
        exit 1
    }

    mkdir -p "$(dirname "$OUTPUT_LOG")"

    local tmp_ids
    tmp_ids="$(mktemp)"
    trap 'rm -f "$tmp_ids"' EXIT

    while IFS= read -r dir; do
        [[ -n "${dir:-}" ]] || continue
        [[ -d "$dir" ]] || continue

        ((dir_count+=1))

        [[ "$VERBOSE" -eq 1 ]] && printf '[SCAN] %s\n' "$dir"

        while IFS= read -r -d '' file; do
            ((file_count+=1))

            playlist_id="$(extract_playlist_id "$file" || true)"
            playlist_id="${playlist_id:-}"

            if [[ -n "$playlist_id" && "$playlist_id" != "null" ]]; then
                printf '%s\n' "$playlist_id" >> "$tmp_ids"
                ((found_count+=1))
                [[ "$VERBOSE" -eq 1 ]] && printf '  [FOUND] %s -> %s\n' "$playlist_id" "$file"
            else
                [[ "$VERBOSE" -eq 1 ]] && printf '  [NO_PLAYLIST_ID] %s\n' "$file"
            fi
        done < <(find "$dir" -type f -name '*.opus' -print0)
    done < <(
        awk '
            /^\[UNEXPECTED\][[:space:]]+/ {
                sub(/^\[UNEXPECTED\][[:space:]]+/, "")
                print
            }
        ' "$INPUT_LOG"
    )

    sort -u "$tmp_ids" | awk 'NF { print "https://music.youtube.com/playlist?list=" $0 }' > "$OUTPUT_LOG"

    echo "Wrote: $OUTPUT_LOG"
    echo
    echo "Unexpected directories scanned: $dir_count"
    echo "Opus files scanned:            $file_count"
    echo "Playlist IDs found:            $found_count"
    echo "Unique playlist URLs written:  $(wc -l < "$OUTPUT_LOG")"
}

main "$@"
