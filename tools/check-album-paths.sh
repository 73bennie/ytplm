#!/usr/bin/env bash
# DESC: Check expected album paths from the ytplm database against disk
# TAGS: bash, sqlite, filesystem, audit, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

source "$PROJECT_ROOT/lib/config.sh"
source "$PROJECT_ROOT/lib/bootstrap.sh"
source "$PROJECT_ROOT/lib/common.sh"

usage() {
    cat <<EOF
Usage: check-album-paths.sh [options]

Options:
  -m, --missing-only   Show only missing album paths
  -h, --help           Show this help
EOF
}

main() {
    local missing_only=0
    local artist
    local album
    local safe_artist
    local safe_album
    local album_path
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

    while IFS='|' read -r artist album; do
        [[ -n "${artist:-}" && -n "${album:-}" ]] || continue

        safe_artist="$(sanitize_filename "$artist")"
        safe_album="$(sanitize_filename "$album")"
        album_path="$DOWNLOAD_DIR/$safe_artist/$safe_album"

        total=$((total + 1))

        if [[ -d "$album_path" ]]; then
            found=$((found + 1))
            #### [[ "$missing_only" -eq 0 ]] && printf '[FOUND] %s\n' "$album_path"
        else
            missing=$((missing + 1))
            printf '[MISSING] %s\n' "$album_path"
        fi
    done < <(
        sqlite3 -separator '|' "$DB" "
            SELECT artist, album
            FROM tracks
            WHERE artist IS NOT NULL
              AND TRIM(artist) != ''
              AND album IS NOT NULL
              AND TRIM(album) != ''
            GROUP BY playlist_id
            ORDER BY artist COLLATE NOCASE, album COLLATE NOCASE;
        "
    )

    echo
    echo "Checked: $total album path(s)"
    echo "Found:   $found"
    echo "Missing: $missing"
}

main "$@"
