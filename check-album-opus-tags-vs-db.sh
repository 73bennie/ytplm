#!/bin/bash
# DESC: Check opus tag ids and playlist_ids under an artist or album dir against the ytplm database
# TAGS: bash, sqlite, ffprobe, jq, opus, tags, ytplm, audit
: << 'DOC'
Scan either:
  - one album directory, or
  - an artist directory containing album subdirs

For each directory that directly contains .opus files, extract track_id and
playlist_id from tags and compare them against the ytplm SQLite database.

Output format:
  id|playlist_id|db data

Color:
  green = match
  red   = problem

Rules:
  - If an id appears 2 or more times in the same scanned album directory,
    every file with that id is red.
  - In duplicate-id cases, show the actual filename on disk.
  - Duplicate-id detection is per album directory, not global across all dirs.
DOC

set -euo pipefail

usage() {
    cat <<EOF
Usage:
  $(basename "$0") /path/to/artist-or-album [path/to/metadata.db]
EOF
}

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

get_tag_field() {
    local file="$1"
    local field="$2"

    ffprobe -v quiet -print_format json -show_streams "$file" |
        jq -r --arg field "$field" '
            first(.streams[]? | select(.codec_type=="audio") | .tags[$field]) // ""
        '
}

sql_escape() {
    printf "%s" "$1" | sed "s/'/''/g"
}

print_album_report() {
    local album_dir="$1"
    local db="$2"

    local total=0
    local ok=0
    local missing_id=0
    local not_in_db=0
    local duplicate_id_on_disk=0
    local playlist_mismatch=0
    local db_duplicate_id=0

    local red green reset
    if [[ -t 1 ]]; then
        red=$'\033[31m'
        green=$'\033[32m'
        reset=$'\033[0m'
    else
        red=""
        green=""
        reset=""
    fi

    local -a files=()
    local file
    while IFS= read -r -d '' file; do
        files+=("$file")
    done < <(find "$album_dir" -maxdepth 1 -type f -name '*.opus' -print0 | sort -z)

    ((${#files[@]} > 0)) || return 0

    declare -A id_counts
    declare -A file_track_id_map
    declare -A file_playlist_id_map

    local track_id
    local playlist_id

    for file in "${files[@]}"; do
        track_id="$(get_tag_field "$file" track_id)"
        [[ -n "$track_id" ]] || track_id="$(get_tag_field "$file" id)"
        playlist_id="$(get_tag_field "$file" playlist_id)"

        file_track_id_map["$file"]="$track_id"
        file_playlist_id_map["$file"]="$playlist_id"

        if [[ -n "$track_id" ]]; then
            id_counts["$track_id"]=$(( ${id_counts["$track_id"]:-0} + 1 ))
        fi
    done

    local db_rows
    local db_playlist_id
    local db_artist
    local db_album
    local db_title
    local db_track_number
    local db_data
    local id_count

    echo "Directory: $album_dir"

    for file in "${files[@]}"; do
        total=$((total + 1))

        track_id="${file_track_id_map["$file"]}"
        playlist_id="${file_playlist_id_map["$file"]}"

        if [[ -z "$track_id" ]]; then
            missing_id=$((missing_id + 1))
            printf '%s%s|%s|%s%s\n' \
                "$red" "<missing>" "${playlist_id:-<empty>}" "MISSING_ID" "$reset"
            continue
        fi

        db_rows="$(sqlite3 "$db" "
            SELECT COUNT(*)
            FROM tracks
            WHERE id = '$(sql_escape "$track_id")';
        ")"

        case "$db_rows" in
            0)
                not_in_db=$((not_in_db + 1))
                printf '%s%s|%s|%s%s\n' \
                    "$red" "$track_id" "${playlist_id:-<empty>}" "NOT_IN_DB" "$reset"
                continue
                ;;
            1)
                IFS='|' read -r db_playlist_id db_artist db_album db_title db_track_number < <(
                    sqlite3 -separator '|' "$db" "
                        SELECT
                            COALESCE(playlist_id, ''),
                            COALESCE(artist, ''),
                            COALESCE(album, ''),
                            COALESCE(title, ''),
                            COALESCE(track_number, '')
                        FROM tracks
                        WHERE id = '$(sql_escape "$track_id")'
                        LIMIT 1;
                    "
                )

                db_data="${db_artist}/${db_album}/${db_track_number}/${db_title}"
                id_count="${id_counts["$track_id"]:-0}"

                if (( id_count > 1 )); then
                    duplicate_id_on_disk=$((duplicate_id_on_disk + 1))
                    printf '%s%s|%s|DUPLICATE_ID_ON_DISK(%s) | %s%s\n' \
                        "$red" "$track_id" "${playlist_id:-<empty>}" \
                        "$id_count" "$(basename "$file")" "$reset"
                elif [[ "$playlist_id" != "$db_playlist_id" ]]; then
                    playlist_mismatch=$((playlist_mismatch + 1))
                    printf '%s%s|%s|DB=%s ; FILE_PLAYLIST_MISMATCH%s\n' \
                        "$red" "$track_id" "${playlist_id:-<empty>}" "$db_data" "$reset"
                else
                    ok=$((ok + 1))
                    printf '%s%s|%s|%s%s\n' \
                        "$green" "$track_id" "${playlist_id:-<empty>}" "$db_data" "$reset"
                fi
                ;;
            *)
                db_duplicate_id=$((db_duplicate_id + 1))
                printf '%s%s|%s|DB_DUPLICATE_ID(%s)%s\n' \
                    "$red" "$track_id" "${playlist_id:-<empty>}" "$db_rows" "$reset"
                ;;
        esac
    done

    echo
    echo "Checked files:          $total"
    echo "OK:                     $ok"
    echo "Missing track_id:       $missing_id"
    echo "Not in DB:              $not_in_db"
    echo "Duplicate id on disk:   $duplicate_id_on_disk"
    echo "Playlist mismatch:      $playlist_mismatch"
    echo "DB duplicate ids:       $db_duplicate_id"
    echo
}

main() {
    local root_dir="${1:-}"
    local db="${2:-$HOME/.bin/ytplm/data/metadata.db}"

    [[ -n "$root_dir" ]] || { usage; exit 1; }
    [[ -d "$root_dir" ]] || die "Directory not found: $root_dir"
    [[ -f "$db" ]] || die "Database not found: $db"

    need_cmd ffprobe
    need_cmd jq
    need_cmd sqlite3

    local found_any=0
    local dir

    while IFS= read -r -d '' dir; do
        found_any=1
        print_album_report "$dir" "$db"
    done < <(
        find "$root_dir" -type d -print0 |
        while IFS= read -r -d '' dir; do
            if find "$dir" -maxdepth 1 -type f -name '*.opus' | grep -q .; then
                printf '%s\0' "$dir"
            fi
        done
    )

    (( found_any > 0 )) || die "No album directories containing .opus files found under: $root_dir"
}

main "$@"
