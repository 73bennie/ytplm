#!/usr/bin/env bash
# DESC: Check expected track paths from the ytplm database against disk
# TAGS: bash, sqlite, filesystem, audit, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

source "$PROJECT_ROOT/lib/config.sh"
source "$PROJECT_ROOT/lib/bootstrap.sh"
source "$PROJECT_ROOT/lib/common.sh"

usage() {
    cat <<EOF
Usage: check-track-paths.sh [options]

Options:
  -m, --missing-only   Show only missing track paths
  -h, --help           Show this help
EOF
}

main() {
    local missing_only=0
    local track_number
    local artist
    local album
    local title
    local safe_artist
    local safe_album
    local safe_title
    local track_path
    local total=0
    local found=0
    local missing=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -m|--missing-only)
                missing_only=1
                shift
                ;;
            -h|--help)
                usage
                return 0
                ;;
            *)
                echo "Unknown option: $1" >&2
                usage >&2
                return 1
                ;;
        esac
    done

    ensure_environment || return $?

    while IFS='|' read -r track_number artist album title; do
        [[ -n "${track_number:-}" && -n "${artist:-}" && -n "${album:-}" && -n "${title:-}" ]] || continue

        safe_artist="$(sanitize_filename "$artist")"
        safe_album="$(sanitize_filename "$album")"
        safe_title="$(sanitize_filename "$title")"

        track_path="$DOWNLOAD_DIR/$safe_artist/$safe_album/$(printf "%02d - %s.opus" "$track_number" "$safe_title")"

        ((total+=1))

        if [[ -f "$track_path" ]]; then
            ((found+=1))
            if [[ "$missing_only" -eq 0 ]]; then
                printf '[FOUND] %s\n' "$track_path"
            fi
        else
            ((missing+=1))
            printf '[MISSING] %s\n' "$track_path"
        fi
    done < <(
        sqlite3 -separator '|' "$DB" "
            SELECT track_number, artist, album, title
            FROM tracks
            WHERE artist IS NOT NULL
              AND TRIM(artist) != ''
              AND album IS NOT NULL
              AND TRIM(album) != ''
              AND title IS NOT NULL
              AND TRIM(title) != ''
            ORDER BY artist COLLATE NOCASE, album COLLATE NOCASE, track_number;
        "
    )

    echo
    echo "Checked: $total track path(s)"
    echo "Found:   $found"
    echo "Missing: $missing"
}

main "$@"
