#!/bin/bash
# DESC: Read problem album queue, fix albums, and remove clean ones from the queue
# TAGS: bash, sqlite, ffprobe, jq, ytplm, audit, queue, rename, interactive

set -euo pipefail

source "$HOME/.bin/ytplm/lib/common.sh"

DB="${1:-$HOME/.bin/ytplm/data/metadata.db}"
QUEUE_FILE="${2:-$HOME/.bin/ytplm/problem-albums.queue}"

declare -a DUP_GROUP_IDS=()
declare -a DUP_GROUP_PLAYLISTS=()
declare -a DUP_GROUP_FILES=()

declare -a RENAME_IDS=()
declare -a RENAME_PLAYLISTS=()
declare -a RENAME_ACTUALS=()
declare -a RENAME_EXPECTEDS=()

declare -a QUEUE_ARTISTS=()
declare -a QUEUE_ALBUMS=()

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

prompt_yes_no() {
    local prompt="$1"
    local reply
    read -r -p "$prompt [y/N] " reply
    [[ "$reply" =~ ^[Yy]$ ]]
}

pause_for_main_menu() {
    read -r -p "Press Enter to return to the main menu... " _
    clear
}

pause_and_refresh() {
    read -r -p "Press Enter to refresh the audit... " _
    clear
    return 10
}

reset_scan_state() {
    DUP_GROUP_IDS=()
    DUP_GROUP_PLAYLISTS=()
    DUP_GROUP_FILES=()

    RENAME_IDS=()
    RENAME_PLAYLISTS=()
    RENAME_ACTUALS=()
    RENAME_EXPECTEDS=()
}

load_queue() {
    QUEUE_ARTISTS=()
    QUEUE_ALBUMS=()

    [[ -f "$QUEUE_FILE" ]] || touch "$QUEUE_FILE"

    while IFS='|' read -r artist album; do
        [[ -n "${artist:-}" && -n "${album:-}" ]] || continue
        if [[ -d "$album" ]]; then
            QUEUE_ARTISTS+=("$artist")
            QUEUE_ALBUMS+=("$album")
        fi
    done < "$QUEUE_FILE"
}

remove_album_from_queue() {
    local target="$1"
    local tmp

    tmp="$(mktemp)"
    awk -F'|' -v target="$target" '$2 != target' "$QUEUE_FILE" > "$tmp"
    mv -- "$tmp" "$QUEUE_FILE"
}

add_duplicate_file() {
    local id="$1"
    local playlist="$2"
    local file="$3"
    local i

    for i in "${!DUP_GROUP_IDS[@]}"; do
        if [[ "${DUP_GROUP_IDS[$i]}" == "$id" ]]; then
            DUP_GROUP_FILES[$i]+=$'\n'"$file"
            return
        fi
    done

    DUP_GROUP_IDS+=("$id")
    DUP_GROUP_PLAYLISTS+=("$playlist")
    DUP_GROUP_FILES+=("$file")
}

print_duplicate_groups() {
    local i
    local group_num=1
    local file_num
    local file

    echo
    echo "Duplicate-id groups:"
    for i in "${!DUP_GROUP_IDS[@]}"; do
        printf '%d) %s | %s\n' \
            "$group_num" "${DUP_GROUP_IDS[$i]}" "${DUP_GROUP_PLAYLISTS[$i]}"
        file_num=1
        while IFS= read -r file; do
            [[ -n "$file" ]] || continue
            printf '   %d.%d) %s\n' "$group_num" "$file_num" "$(basename "$file")"
            file_num=$((file_num + 1))
        done <<< "${DUP_GROUP_FILES[$i]}"
        group_num=$((group_num + 1))
    done
    echo
}

duplicate_menu() {
    local choice
    local group_idx
    local subchoice
    local files=()
    local file
    local keep_idx
    local del_idx
    local idx

    while true; do
        print_duplicate_groups
        echo "Duplicate options:"
        echo "  number  inspect a group"
        echo "  q       quit duplicate menu"
        read -r -p "> " choice

        case "$choice" in
            q|Q) return 0 ;;
            ''|*[!0-9]*) echo "Invalid selection." ;;
            *)
                group_idx=$((choice - 1))
                if (( group_idx < 0 || group_idx >= ${#DUP_GROUP_IDS[@]} )); then
                    echo "Invalid group."
                    continue
                fi

                files=()
                while IFS= read -r file; do
                    [[ -n "$file" ]] || continue
                    files+=("$file")
                done <<< "${DUP_GROUP_FILES[$group_idx]}"

                echo
                echo "Group: ${DUP_GROUP_IDS[$group_idx]} | ${DUP_GROUP_PLAYLISTS[$group_idx]}"
                for idx in "${!files[@]}"; do
                    printf '  %d) %s\n' "$((idx + 1))" "${files[$idx]}"
                done
                echo
                echo "Actions:"
                echo "  d N   delete one file"
                echo "  k N   keep file N, delete the others"
                echo "  x     delete all files in this group"
                echo "  b     back"
                read -r -p "> " subchoice keep_idx

                case "$subchoice" in
                    d)
                        [[ "${keep_idx:-}" =~ ^[0-9]+$ ]] || { echo "Need a file number."; continue; }
                        del_idx=$((keep_idx - 1))
                        (( del_idx >= 0 && del_idx < ${#files[@]} )) || { echo "Invalid file number."; continue; }

                        if prompt_yes_no "Delete ${files[$del_idx]}?"; then
                            rm -f -- "${files[$del_idx]}"
                            echo "Deleted."
                            pause_and_refresh
                            return 10
                        fi
                        ;;
                    k)
                        [[ "${keep_idx:-}" =~ ^[0-9]+$ ]] || { echo "Need a file number."; continue; }
                        keep_idx=$((keep_idx - 1))
                        (( keep_idx >= 0 && keep_idx < ${#files[@]} )) || { echo "Invalid file number."; continue; }

                        echo "Will keep: ${files[$keep_idx]}"
                        for idx in "${!files[@]}"; do
                            [[ "$idx" -eq "$keep_idx" ]] && continue
                            echo "Will delete: ${files[$idx]}"
                        done
                        if prompt_yes_no "Proceed?"; then
                            for idx in "${!files[@]}"; do
                                [[ "$idx" -eq "$keep_idx" ]] && continue
                                rm -f -- "${files[$idx]}"
                            done
                            echo "Done."
                            pause_and_refresh
                            return 10
                        fi
                        ;;
                    x)
                        for idx in "${!files[@]}"; do
                            echo "Will delete: ${files[$idx]}"
                        done
                        if prompt_yes_no "Delete all files in this duplicate group?"; then
                            for idx in "${!files[@]}"; do
                                rm -f -- "${files[$idx]}"
                            done
                            echo "Done."
                            pause_and_refresh
                            return 10
                        fi
                        ;;
                    b|B) ;;
                    *) echo "Invalid action." ;;
                esac
                ;;
        esac
    done
}

print_rename_candidates() {
    local i

    echo
    echo "Rename candidates:"
    for i in "${!RENAME_IDS[@]}"; do
        printf '%d) %s | %s\n' "$((i + 1))" "${RENAME_IDS[$i]}" "${RENAME_PLAYLISTS[$i]}"
        printf '   FROM: %s\n' "${RENAME_ACTUALS[$i]}"
        printf '     TO: %s\n' "${RENAME_EXPECTEDS[$i]}"
    done
    echo
}

do_rename_one() {
    local idx="$1"
    local actual="${RENAME_ACTUALS[$idx]}"
    local expected="${RENAME_EXPECTEDS[$idx]}"

    mkdir -p -- "$(dirname "$expected")"

    if [[ -e "$expected" ]]; then
        echo "Target already exists:"
        echo "  $expected"
        return 1
    fi

    if prompt_yes_no "Rename to canonical path?"; then
        mv -- "$actual" "$expected"
        echo "Renamed."
        pause_and_refresh
        return 10
    fi

    return 0
}

do_rename_all() {
    local i
    local actual
    local expected

    for i in "${!RENAME_IDS[@]}"; do
        actual="${RENAME_ACTUALS[$i]}"
        expected="${RENAME_EXPECTEDS[$i]}"

        mkdir -p -- "$(dirname "$expected")"

        if [[ -e "$expected" ]]; then
            echo "Skipping, target exists:"
            echo "  $expected"
            continue
        fi

        echo "Rename:"
        echo "  FROM: $actual"
        echo "    TO: $expected"
        mv -- "$actual" "$expected"
    done

    echo "Done."
    pause_and_refresh
    return 10
}

rename_menu() {
    local choice
    local idx
    local rc

    while true; do
        print_rename_candidates
        echo "Rename options:"
        echo "  number  rename one"
        echo "  a       rename all"
        echo "  q       quit rename menu"
        read -r -p "> " choice

        case "$choice" in
            q|Q) return 0 ;;
            a|A)
                if prompt_yes_no "Rename all listed candidates?"; then
                    rc=0
                    do_rename_all || rc=$?
                    if (( rc == 10 )); then
                        return 10
                    fi
                fi
                ;;
            ''|*[!0-9]*) echo "Invalid selection." ;;
            *)
                idx=$((choice - 1))
                if (( idx < 0 || idx >= ${#RENAME_IDS[@]} )); then
                    echo "Invalid candidate."
                    continue
                fi
                rc=0
                do_rename_one "$idx" || rc=$?
                if (( rc == 10 )); then
                    return 10
                fi
                ;;
        esac
    done
}

main_menu() {
    local choice
    local rc

    while true; do
        echo
        echo "Problems found. Choose one:"
        if (( ${#DUP_GROUP_IDS[@]} > 0 )); then
            echo "  1) Duplicates"
        fi
        if (( ${#RENAME_IDS[@]} > 0 )); then
            echo "  2) Renames"
        fi
        echo "  q) Quit"
        read -r -p "> " choice

        case "$choice" in
            1)
                if (( ${#DUP_GROUP_IDS[@]} > 0 )); then
                    rc=0
                    duplicate_menu || rc=$?
                    if (( rc == 10 )); then
                        return 10
                    fi
                fi
                ;;
            2)
                if (( ${#RENAME_IDS[@]} > 0 )); then
                    rc=0
                    rename_menu || rc=$?
                    if (( rc == 10 )); then
                        return 10
                    fi
                fi
                ;;
            q|Q) return 0 ;;
            *) echo "Invalid selection." ;;
        esac
    done
}

run_album_audit() {
    local album_dir="$1"

    reset_scan_state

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

    ((${#files[@]} > 0)) || {
        remove_album_from_queue "$album_dir_abs"
        return 20
    }

    declare -A id_counts=()
    declare -A file_track_id=()
    declare -A file_playlist_id=()

    local track_id
    local file_playlist_id

    for file in "${files[@]}"; do
        track_id="$(get_tag "$file" track_id)"
        [[ -n "$track_id" ]] || track_id="$(get_tag "$file" id)"
        file_playlist_id="$(get_tag "$file" playlist_id)"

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
    local id_count
    local problems_found=0

    for file in "${files[@]}"; do
        track_id="${file_track_id["$file"]}"
        file_playlist_id="${file_playlist_id["$file"]}"

        if [[ -z "$track_id" ]]; then
            printf '%s%s|%s|%s%s\n' \
                "$red" "<missing>" "${file_playlist_id:-<empty>}" "MISSING_ID" "$reset"
            problems_found=1
            continue
        fi

        db_rows="$(sqlite3 "$DB" "
            SELECT COUNT(*)
            FROM tracks
            WHERE id = '$(sql_escape "$track_id")';
        ")"

        case "$db_rows" in
            0)
                printf '%s%s|%s|%s%s\n' \
                    "$red" "$track_id" "${file_playlist_id:-<empty>}" "NOT_IN_DB" "$reset"
                problems_found=1
                continue
                ;;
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
                        WHERE id = '$(sql_escape "$track_id")'
                        LIMIT 1;
                    "
                )

                db_data="${db_artist}/${db_album}/${db_track_number}/${db_title}"
                id_count="${id_counts["$track_id"]:-0}"

                if (( id_count > 1 )); then
                    printf '%s%s|%s|DUPLICATE_ID_ON_DISK(%s) | %s%s\n' \
                        "$red" "$track_id" "${file_playlist_id:-<empty>}" \
                        "$id_count" "$(basename "$file")" "$reset"
                    add_duplicate_file "$track_id" "${file_playlist_id:-<empty>}" "$file"
                    problems_found=1
                    continue
                fi

                if [[ "$file_playlist_id" != "$db_playlist_id" ]]; then
                    printf '%s%s|%s|DB=%s ; FILE_PLAYLIST_MISMATCH%s\n' \
                        "$red" "$track_id" "${file_playlist_id:-<empty>}" "$db_data" "$reset"
                    problems_found=1
                    continue
                fi

                safe_artist="$(sanitize_filename "$db_artist")"
                safe_album="$(sanitize_filename "$db_album")"
                safe_title="$(sanitize_filename "$db_title")"

                expected_path="$parent_dir/$safe_artist/$safe_album/$(printf '%02d - %s.opus' "$db_track_number" "$safe_title")"
                actual_path="$(realpath "$file")"

                if [[ "$actual_path" != "$expected_path" ]]; then
                    actual_rel="${actual_path#"$parent_dir/"}"
                    expected_rel="${expected_path#"$parent_dir/"}"

                    printf '%s%s|%s|PATH_MISMATCH | %s%s\n' \
                        "$red" "$track_id" "${file_playlist_id:-<empty>}" \
                        "$actual_rel" "$reset"

                    printf '%s%s|%s|RENAME | %s%s\n' \
                        "$yellow" "$track_id" "${file_playlist_id:-<empty>}" \
                        "$expected_rel" "$reset"

                    RENAME_IDS+=("$track_id")
                    RENAME_PLAYLISTS+=("${file_playlist_id:-<empty>}")
                    RENAME_ACTUALS+=("$actual_path")
                    RENAME_EXPECTEDS+=("$expected_path")
                    problems_found=1
                else
                    printf '%s%s|%s|%s%s\n' \
                        "$green" "$track_id" "${file_playlist_id:-<empty>}" "$db_data" "$reset"
                fi
                ;;
            *)
                printf '%s%s|%s|DB_DUPLICATE_ID(%s)%s\n' \
                    "$red" "$track_id" "${file_playlist_id:-<empty>}" "$db_rows" "$reset"
                problems_found=1
                ;;
        esac
    done

    if (( problems_found == 0 )); then
        remove_album_from_queue "$album_dir_abs"
        echo
        echo "No problems found. Removed from queue."
        pause_for_main_menu
        return 20
    fi

    if [[ -t 0 && -t 1 ]]; then
        local rc=0
        main_menu || rc=$?
        if (( rc == 10 )); then
            return 10
        fi
    fi

    return 0
}

choose_artist() {
    local -a unique_artists=()
    local i
    local choice

    mapfile -t unique_artists < <(printf '%s\n' "${QUEUE_ARTISTS[@]}" | sort -u)

    echo "Artists with queued problem albums:"
    for i in "${!unique_artists[@]}"; do
        printf "%d) %s\n" "$((i + 1))" "${unique_artists[$i]}"
    done
    echo "q) quit"

    read -r -p "> " choice

    case "$choice" in
        q|Q) return 1 ;;
        ''|*[!0-9]*) echo "Invalid selection."; return 2 ;;
    esac

    choice=$((choice - 1))
    (( choice >= 0 && choice < ${#unique_artists[@]} )) || { echo "Invalid selection."; return 2; }

    SELECTED_ARTIST="${unique_artists[$choice]}"
    return 0
}

choose_album_for_artist() {
    local -a matches=()
    local i
    local choice

    echo
    echo "Problem albums for: $SELECTED_ARTIST"

    for i in "${!QUEUE_ALBUMS[@]}"; do
        if [[ "${QUEUE_ARTISTS[$i]}" == "$SELECTED_ARTIST" ]]; then
            matches+=("${QUEUE_ALBUMS[$i]}")
        fi
    done

    for i in "${!matches[@]}"; do
        printf "%d) %s\n" "$((i + 1))" "$(basename "${matches[$i]}")"
    done
    echo "b) back"

    read -r -p "> " choice

    case "$choice" in
        b|B) return 1 ;;
        ''|*[!0-9]*) echo "Invalid selection."; return 2 ;;
    esac

    choice=$((choice - 1))
    (( choice >= 0 && choice < ${#matches[@]} )) || { echo "Invalid selection."; return 2; }

    SELECTED_ALBUM="${matches[$choice]}"
    return 0
}

main() {
    local rc

    need_cmd ffprobe
    need_cmd jq
    need_cmd sqlite3
    [[ -f "$DB" ]] || die "Database not found: $DB"

    while true; do
        clear
        load_queue

        if (( ${#QUEUE_ALBUMS[@]} == 0 )); then
            echo "Queue is empty."
            echo "Run the scan script again when you want a fresh snapshot."
            exit 0
        fi

        SELECTED_ARTIST=""
        SELECTED_ALBUM=""

        if ! choose_artist; then
            exit 0
        fi

        while true; do
            if ! choose_album_for_artist; then
                break
            fi

            clear
            while true; do
                rc=0
                run_album_audit "$SELECTED_ALBUM" || rc=$?

                case "$rc" in
                    10) continue ;;
                    20) break ;;
                    0) break ;;
                    *) exit "$rc" ;;
                esac
            done

            break
        done
    done
}

main "$@"
