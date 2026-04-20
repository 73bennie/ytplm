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

# Logs written when using filtered modes.
MISSING_LOG="$PROJECT_ROOT/logs/missing-artist-paths.log"
UNEXPECTED_LOG="$PROJECT_ROOT/logs/unexpected-artist-paths.log"

usage() {
    cat <<EOF
Usage: check-artist-paths.sh [options]

Options:
  -m, --missing-only      Show only missing artist directories and write log
  -u, --unexpected-only   Show only unexpected artist directories and write log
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

setup_mode_log() {
    local log_path="${1:-}"

    [[ -n "$log_path" ]] || return 0

    mkdir -p "$(dirname "$log_path")"
    : > "$log_path"
    exec > >(tee "$log_path")
}

main() {
    local missing_only=0
    local unexpected_only=0
    local quiet_ok=0
    local active_log=""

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

    if [[ "$missing_only" -eq 1 && "$unexpected_only" -eq 1 ]]; then
        echo "Use either -m or -u, not both." >&2
        return 1
    fi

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

    if [[ "$missing_only" -eq 1 ]]; then
        active_log="$MISSING_LOG"
    elif [[ "$unexpected_only" -eq 1 ]]; then
        active_log="$UNEXPECTED_LOG"
    fi

    setup_mode_log "$active_log"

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

    if [[ -n "$active_log" ]]; then
        echo
        echo "Log written to: $active_log"
    fi
}

main "$@"
