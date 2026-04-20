#!/usr/bin/env bash
# DESC: Check expected artist directories from the ytplm database against disk
# TAGS: bash, sqlite, filesystem, audit, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

source "$PROJECT_ROOT/lib/config.sh"
source "$PROJECT_ROOT/lib/bootstrap.sh"
source "$PROJECT_ROOT/lib/common.sh"

# Top-level directories under $DOWNLOAD_DIR to ignore during artist audit.
# Add names exactly as they appear on disk.
IGNORED_ARTIST_DIRS=(
    ".thumbnails"
    "Seagate"
)

usage() {
    cat <<EOF
Usage: check-artist-paths.sh [options]

Options:
  -m, --missing-only      Show only missing artist directories
  -u, --unexpected-only   Show only unexpected artist directories
  -q, --quiet-ok          Suppress [OK] lines
  -h, --help              Show this help
EOF
}

is_ignored_artist_dir() {
    local name="${1:-}"
    local ignored

    for ignored in "${IGNORED_ARTIST_DIRS[@]}"; do
        [[ "$name" == "$ignored" ]] && return 0
    done

    return 1
}

main() {
    local missing_only=0
    local unexpected_only=0
    local quiet_ok=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -m|--missing-only)
                missing_only=1
                shift
                ;;
            -u|--unexpected-only)
                unexpected_only=1
                shift
                ;;
            -q|--quiet-ok)
                quiet_ok=1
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

    declare -A expected_artists=()
    declare -A actual_artists=()
    declare -a ok_list=()
    declare -a missing_list=()
    declare -a unexpected_list=()

    local artist
    local safe_artist
    local artist_path

    while IFS= read -r artist; do
        [[ -n "${artist:-}" ]] || continue
        safe_artist="$(sanitize_filename "$artist")"
        [[ -n "${safe_artist:-}" ]] || continue
        expected_artists["$safe_artist"]=1
    done < <(
        sqlite3 -noheader "$DB" "
            SELECT DISTINCT artist
            FROM tracks
            WHERE artist IS NOT NULL
              AND TRIM(artist) != ''
            ORDER BY artist COLLATE NOCASE;
        "
    )

    while IFS= read -r -d '' artist_path; do
        artist="${artist_path##*/}"
        [[ -n "${artist:-}" ]] || continue
        is_ignored_artist_dir "$artist" && continue
        actual_artists["$artist"]=1
    done < <(
        find "$DOWNLOAD_DIR" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z
    )

    while IFS= read -r safe_artist; do
        [[ -n "${safe_artist:-}" ]] || continue
        if [[ -n "${actual_artists[$safe_artist]+x}" ]]; then
            ok_list+=("$safe_artist")
        else
            missing_list+=("$safe_artist")
        fi
    done < <(printf '%s\n' "${!expected_artists[@]}" | sort -f)

    while IFS= read -r artist; do
        [[ -n "${artist:-}" ]] || continue
        if [[ -z "${expected_artists[$artist]+x}" ]]; then
            unexpected_list+=("$artist")
        fi
    done < <(printf '%s\n' "${!actual_artists[@]}" | sort -f)

    if [[ "$unexpected_only" -eq 0 ]]; then
        if [[ "$missing_only" -eq 0 && "$quiet_ok" -eq 0 ]]; then
            for artist in "${ok_list[@]}"; do
                printf '[OK] %s/%s\n' "$DOWNLOAD_DIR" "$artist"
            done
        fi

        for artist in "${missing_list[@]}"; do
            printf '[MISSING] %s/%s\n' "$DOWNLOAD_DIR" "$artist"
        done
    fi

    if [[ "$missing_only" -eq 0 ]]; then
        for artist in "${unexpected_list[@]}"; do
            printf '[UNEXPECTED] %s/%s\n' "$DOWNLOAD_DIR" "$artist"
        done
    fi

    echo
    echo "Expected artist dirs: ${#expected_artists[@]}"
    echo "Actual artist dirs:   ${#actual_artists[@]}"
    echo "OK:                  ${#ok_list[@]}"
    echo "Missing:             ${#missing_list[@]}"
    echo "Unexpected:          ${#unexpected_list[@]}"
}

main "$@"
