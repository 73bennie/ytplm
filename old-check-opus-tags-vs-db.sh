#!/bin/bash
# DESC: Check opus tag ids and playlist_ids in one album dir against the ytplm database
# TAGS: bash, sqlite, ffprobe, jq, opus, tags, ytplm, audit, paths, rename
: << 'DOC'
Scan all .opus files in a single directory, extract track_id and playlist_id
from tags, and compare them against the ytplm SQLite database.

Checks:
  - id exists in DB
  - playlist_id matches DB
  - duplicate ids on disk
  - actual full path matches expected sanitized path derived from DB

Output format:
  id|playlist_id|db data

Color:
  green  = match
  red    = problem
  yellow = dry-run rename target

Rules:
  - If an id appears 2 or more times in the scanned directory, every file with
    that id is red.
  - In duplicate-id cases, show the actual filename on disk.
  - Path mismatch compares the real full path to the expected sanitized full path
    built from DB artist/album/track_number/title using the real ytplm
    sanitize_filename() from lib/common.sh.
  - With --dry-run, show proposed rename targets for safe path mismatches.

Usage:
  check-opus-tags-vs-db.sh /path/to/album
  check-opus-tags-vs-db.sh --dry-run /path/to/album
  check-opus-tags-vs-db.sh /path/to/album /path/to/metadata.db
DOC

set -euo pipefail

source "$HOME/.bin/ytplm/lib/common.sh"

usage() {
    cat <<EOF
Usage:
  $(basename "$0") [--dry-run] /path/to/album [path/to/metadata.db]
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

main() {
    local dry_run=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                dry_run=1
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            --)
                shift
                break
                ;;
            -*)
                die "Unknown option: $1"
                ;;
            *)
                break
                ;;
        esac
    done

    local album_dir="${1:-}"
    local db="${2:-$HOME/.bin/ytplm/data/metadata.db}"

    [[ -n "$album_dir" ]] || { usage; exit 1; }
    [[ -d "$album_dir" ]] || die "Directory not found: $album_dir"
    [[ -f "$db" ]] || die "Database not found: $db"

    need_cmd ffprobe
    need_cmd jq
    need_cmd sqlite3
    need_cmd realpath

    local total=0
    local ok=0
    local missing_id=0
    local not_in_db=0
    local duplicate_id_on_disk=0
    local playlist_mismatch=0
    local path_mismatch=0
    local rename_proposals=0
    local db_duplicate_id=0

    local red green yellow reset
    if [[ -t 1 ]]; then
        red=$'\033[31m'
        green=$'\033[32m'
        yellow=$'\033[33m'
        reset=$'\033[0m'
    else
        red=""
        green=""
        yellow=""
        reset=""
    fi

    local album_dir_abs
    album_dir_abs="$(realpath "$album_dir")"

    local parent_dir
    parent_dir="$(dirname "$(dirname "$album_dir_abs")")"

    local -a files=()
    local file
    while IFS= read -r -d '' file; do
        files+=("$file")
    done < <(find "$album_dir_abs" -maxdepth 1 -type f -name '*.opus' -print0 | sort -z)

    ((${#files[@]} > 0)) || die "No .opus files found in: $album_dir"

    declare -A id_counts
    declare -A file_track_id
    declare -A file_playlist_id

    local track_id
    local file_playlist_id
    local id_count

    for file in "${files[@]}"; do
        track_id="$(get_tag_field "$file" track_id)"
        [[ -n "$track_id" ]] || track_id="$(get_tag_field "$file" id)"
        file_playlist_id="$(get_tag_field "$file" playlist_id)"

        file_track_id["$file"]="$track_id"
        file_playlist_id["$file"]="$file_playlist_id"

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
    local safe_artist
    local safe_album
    local safe_title
    local expected_path
    local actual_path
    local actual_rel
    local expected_rel

    for file in "${files[@]}"; do
        total=$((total + 1))

        track_id="${file_track_id["$file"]}"
        file_playlist_id="${file_playlist_id["$file"]}"

        if [[ -z "$track_id" ]]; then
            missing_id=$((missing_id + 1))
            printf '%s%s|%s|%s%s\n' \
                "$red" "<missing>" "${file_playlist_id:-<empty>}" "MISSING_ID" "$reset"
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
                    "$red" "$track_id" "${file_playlist_id:-<empty>}" "NOT_IN_DB" "$reset"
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
                        "$red" "$track_id" "${file_playlist_id:-<empty>}" \
                        "$id_count" "$(basename "$file")" "$reset"
                elif [[ "$file_playlist_id" != "$db_playlist_id" ]]; then
                    playlist_mismatch=$((playlist_mismatch + 1))
                    printf '%s%s|%s|DB=%s ; FILE_PLAYLIST_MISMATCH%s\n' \
                        "$red" "$track_id" "${file_playlist_id:-<empty>}" "$db_data" "$reset"
                else
                    safe_artist="$(sanitize_filename "$db_artist")"
                    safe_album="$(sanitize_filename "$db_album")"
                    safe_title="$(sanitize_filename "$db_title")"

                    expected_path="$parent_dir/$safe_artist/$safe_album/$(printf '%02d - %s.opus' "$db_track_number" "$safe_title")"
                    actual_path="$(realpath "$file")"

                    if [[ "$actual_path" != "$expected_path" ]]; then
                        path_mismatch=$((path_mismatch + 1))

                        actual_rel="${actual_path#"$parent_dir/"}"
                        expected_rel="${expected_path#"$parent_dir/"}"

                        printf '%s%s|%s|PATH_MISMATCH | %s%s\n' \
                            "$red" "$track_id" "${file_playlist_id:-<empty>}" \
                            "$actual_rel" "$reset"

                        if (( dry_run == 1 )); then
                            rename_proposals=$((rename_proposals + 1))
                            printf '%s%s|%s|RENAME | %s%s\n' \
                                "$yellow" "$track_id" "${file_playlist_id:-<empty>}" \
                                "$expected_rel" "$reset"
                        fi
                    else
                        ok=$((ok + 1))
                        printf '%s%s|%s|%s%s\n' \
                            "$green" "$track_id" "${file_playlist_id:-<empty>}" "$db_data" "$reset"
                    fi
                fi
                ;;
            *)
                db_duplicate_id=$((db_duplicate_id + 1))
                printf '%s%s|%s|DB_DUPLICATE_ID(%s)%s\n' \
                    "$red" "$track_id" "${file_playlist_id:-<empty>}" "$db_rows" "$reset"
                ;;
        esac
    done

    echo
    echo "Directory:              $album_dir_abs"
    echo "Checked files:          $total"
    echo "OK:                     $ok"
    echo "Missing track_id:       $missing_id"
    echo "Not in DB:              $not_in_db"
    echo "Duplicate id on disk:   $duplicate_id_on_disk"
    echo "Playlist mismatch:      $playlist_mismatch"
    echo "Path mismatch:          $path_mismatch"
    echo "Rename proposals:       $rename_proposals"
    echo "DB duplicate ids:       $db_duplicate_id"
}

main "$@"
