#!/bin/bash
# DESC: Scan ~/Music once and write album dirs with problems to a queue file
# TAGS: bash, sqlite, ffprobe, jq, ytplm, audit, queue

set -euo pipefail

source "$HOME/.bin/ytplm/lib/common.sh"

MUSIC_ROOT="$HOME/Music"
DB="${1:-$HOME/.bin/ytplm/data/metadata.db}"
QUEUE_FILE="${2:-$HOME/.bin/ytplm/problem-albums.queue}"

need_cmd() {
    command -v "$1" >/dev/null || {
        echo "Missing command: $1" >&2
        exit 1
    }
}

get_tag() {
    local file="$1"
    local key="$2"

    ffprobe -v quiet -print_format json -show_streams "$file" |
        jq -r --arg k "$key" '
            first(.streams[]? | select(.codec_type=="audio") | .tags[$k]) // ""
        '
}

sql_escape() {
    printf "%s" "$1" | sed "s/'/''/g"
}

album_has_problems() {
    local dir="$1"
    local parent_dir
    local file
    local id
    local playlist_id
    local db_rows
    local db_playlist_id
    local db_artist
    local db_album
    local db_title
    local db_track_number
    local safe_artist
    local safe_album
    local safe_title
    local expected_path
    local actual_path

    declare -A id_counts=()

    parent_dir="$(dirname "$(dirname "$(realpath "$dir")")")"

    while IFS= read -r -d '' file; do
        id="$(get_tag "$file" track_id)"
        [[ -n "$id" ]] || id="$(get_tag "$file" id)"

        if [[ -z "$id" ]]; then
            return 0
        fi

        id_counts["$id"]=$(( ${id_counts["$id"]:-0} + 1 ))
    done < <(find "$dir" -maxdepth 1 -type f -name '*.opus' -print0)

    for id in "${!id_counts[@]}"; do
        if (( id_counts["$id"] > 1 )); then
            return 0
        fi
    done

    while IFS= read -r -d '' file; do
        id="$(get_tag "$file" track_id)"
        [[ -n "$id" ]] || id="$(get_tag "$file" id)"
        playlist_id="$(get_tag "$file" playlist_id)"

        [[ -n "$id" ]] || return 0

        db_rows="$(sqlite3 "$DB" "
            SELECT COUNT(*)
            FROM tracks
            WHERE id = '$(sql_escape "$id")';
        ")"

        case "$db_rows" in
            0) return 0 ;;
            1)
                IFS='|' read -r db_playlist_id db_artist db_album db_title db_track_number < <(
                    sqlite3 -separator '|' "$DB" "
                        SELECT
                            COALESCE(playlist_id, ''),
                            COALESCE(artist, ''),
                            COALESCE(album, ''),
                            COALESCE(title, ''),
                            COALESCE(track_number, '')
                        FROM tracks
                        WHERE id = '$(sql_escape "$id")'
                        LIMIT 1;
                    "
                )

                if [[ "$playlist_id" != "$db_playlist_id" ]]; then
                    return 0
                fi

                safe_artist="$(sanitize_filename "$db_artist")"
                safe_album="$(sanitize_filename "$db_album")"
                safe_title="$(sanitize_filename "$db_title")"

                expected_path="$parent_dir/$safe_artist/$safe_album/$(printf '%02d - %s.opus' "$db_track_number" "$safe_title")"
                actual_path="$(realpath "$file")"

                if [[ "$actual_path" != "$expected_path" ]]; then
                    return 0
                fi
                ;;
            *)
                return 0
                ;;
        esac
    done < <(find "$dir" -maxdepth 1 -type f -name '*.opus' -print0)

    return 1
}

main() {
    echo "[INFO] Music root: $MUSIC_ROOT"
    echo "[INFO] Database:   $DB"
    echo "[INFO] Queue file: $QUEUE_FILE"
    echo "[INFO] Starting scan..."

    local artist_dir
    local album_dir
    local artist_name
    local count=0

    need_cmd ffprobe
    need_cmd jq
    need_cmd sqlite3
    [[ -d "$MUSIC_ROOT" ]] || { echo "Music root not found: $MUSIC_ROOT" >&2; exit 1; }
    [[ -f "$DB" ]] || { echo "Database not found: $DB" >&2; exit 1; }

    : > "$QUEUE_FILE"

    while IFS= read -r -d '' artist_dir; do
        artist_name="$(basename "$artist_dir")"
        echo "[ARTIST] $artist_name"


        while IFS= read -r -d '' album_dir; do
            echo "  [CHECK] $(basename "$album_dir")"

            if find "$album_dir" -maxdepth 1 -type f -name '*.opus' | grep -q .; then
                if album_has_problems "$album_dir"; then
                    printf '%s|%s\n' "$artist_name" "$(realpath "$album_dir")" >> "$QUEUE_FILE"
                    echo "  [PROBLEM] $(basename "$album_dir")"

                    count=$((count + 1))
                fi
            fi
        done < <(find "$artist_dir" -mindepth 1 -maxdepth 1 -type d -print0)

    done < <(find "$MUSIC_ROOT" -mindepth 1 -maxdepth 1 -type d -print0)

    echo "[DONE] Wrote $count problem album(s) to:"
    echo "  $QUEUE_FILE"
}

main "$@"
