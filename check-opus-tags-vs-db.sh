#!/bin/bash
# DESC: Global scan of ~/Music → fix albums with issues
# TAGS: bash, sqlite, ffprobe, jq, ytplm, audit, interactive

set -euo pipefail

source "$HOME/.bin/ytplm/lib/common.sh"

MUSIC_ROOT="$HOME/Music"
DB="$HOME/.bin/ytplm/data/metadata.db"

########################################
# utils
########################################

need_cmd() { command -v "$1" >/dev/null || { echo "Missing $1"; exit 1; }; }

get_tag() {
    ffprobe -v quiet -print_format json -show_streams "$1" |
    jq -r --arg k "$2" '
        first(.streams[]? | select(.codec_type=="audio") | .tags[$k]) // ""
    '
}

sql_escape() { sed "s/'/''/g" <<<"$1"; }

pause_refresh() {
    read -r -p "Press Enter to refresh... " _
    clear
}

########################################
# detect album problems (FAST PASS)
########################################

album_has_problems() {
    local dir="$1"
    local f id count
    declare -A seen=()

    while IFS= read -r -d '' f; do
        id="$(get_tag "$f" track_id)"
        [[ -z "$id" ]] && return 0
        seen["$id"]=$(( ${seen["$id"]:-0} + 1 ))
    done < <(find "$dir" -maxdepth 1 -type f -name '*.opus' -print0)

    for id in "${!seen[@]}"; do
        (( seen[$id] > 1 )) && return 0
    done

    return 1
}

########################################
# build problem index
########################################

build_problem_index() {
    PROBLEM_ARTISTS=()
    PROBLEM_ALBUMS=()

    local artist album path

    while IFS= read -r -d '' artist; do
        while IFS= read -r -d '' album; do
            if album_has_problems "$album"; then
                PROBLEM_ARTISTS+=("$(basename "$artist")")
                PROBLEM_ALBUMS+=("$album")
            fi
        done < <(find "$artist" -mindepth 1 -maxdepth 1 -type d -print0)
    done < <(find "$MUSIC_ROOT" -mindepth 1 -maxdepth 1 -type d -print0)
}

########################################
# menus
########################################

artist_menu() {
    local i choice unique=()
    mapfile -t unique < <(printf "%s\n" "${PROBLEM_ARTISTS[@]}" | sort -u)

    echo "Artists with problems:"
    for i in "${!unique[@]}"; do
        printf "%d) %s\n" $((i+1)) "${unique[$i]}"
    done
    echo "q) quit"

    read -r -p "> " choice
    [[ "$choice" == q ]] && exit 0

    SELECTED_ARTIST="${unique[$((choice-1))]}"
}

album_menu() {
    local i idx=0 choice

    echo
    echo "Albums for: $SELECTED_ARTIST"

    for i in "${!PROBLEM_ALBUMS[@]}"; do
        if [[ "${PROBLEM_ARTISTS[$i]}" == "$SELECTED_ARTIST" ]]; then
            idx=$((idx+1))
            printf "%d) %s\n" "$idx" "$(basename "${PROBLEM_ALBUMS[$i]}")"
            MAP[$idx]="$i"
        fi
    done

    echo "b) back"
    read -r -p "> " choice

    [[ "$choice" == b ]] && return 1

    SELECTED_ALBUM="${PROBLEM_ALBUMS[${MAP[$choice]}]}"
}

########################################
# full audit (your previous logic simplified)
########################################

audit_album() {
    local dir="$1"
    local f id pid dbp artist album title tn
    local parent expected actual

    parent="$(dirname "$(dirname "$(realpath "$dir")")")"

    declare -A seen=()

    while IFS= read -r -d '' f; do
        id="$(get_tag "$f" track_id)"
        pid="$(get_tag "$f" playlist_id)"

        seen["$id"]=$(( ${seen["$id"]:-0} + 1 ))

        if [[ -z "$id" ]]; then
            echo "MISSING_ID"
            continue
        fi

        count=$(sqlite3 "$DB" "select count(*) from tracks where id='$(sql_escape <<<"$id")'")
        (( count == 0 )) && echo "NOT_IN_DB $id" && continue
        (( count > 1 )) && echo "DB_DUP $id" && continue

        IFS='|' read -r dbp artist album title tn < <(
            sqlite3 -separator '|' "$DB" "
            select playlist_id,artist,album,title,track_number
            from tracks where id='$(sql_escape <<<"$id")'"
        )

        (( seen[$id] > 1 )) && echo "DUP $id $(basename "$f")" && continue
        [[ "$pid" != "$dbp" ]] && echo "PLAYLIST_MISMATCH $id" && continue

        expected="$parent/$(sanitize_filename "$artist")/$(sanitize_filename "$album")/$(printf '%02d - %s.opus' "$tn" "$(sanitize_filename "$title")")"
        actual="$(realpath "$f")"

        if [[ "$actual" != "$expected" ]]; then
            echo "PATH_MISMATCH $actual"
            echo "RENAME $expected"
        else
            echo "OK $id"
        fi

    done < <(find "$dir" -maxdepth 1 -type f -name '*.opus' -print0)
}

########################################
# fix loop
########################################

fix_loop() {
    while true; do
        clear
        audit_album "$SELECTED_ALBUM" | tee /tmp/audit.out

        if ! grep -q -v "^OK" /tmp/audit.out; then
            echo
            echo "No problems."
            read -r -p "Press Enter..." _
            return
        fi

        echo
        echo "1) Fix renames"
        echo "2) Fix duplicates"
        echo "b) back"
        read -r -p "> " c

        case "$c" in
            1)
                grep "^RENAME " /tmp/audit.out | while read -r _ target; do
                    echo "Rename → $target"
                done
                pause_refresh
                ;;
            2)
                echo "Duplicate handling not fully wired yet"
                pause_refresh
                ;;
            b) return ;;
        esac
    done
}

########################################
# main loop
########################################

main() {
    need_cmd ffprobe
    need_cmd jq
    need_cmd sqlite3

    while true; do
        clear
        build_problem_index

        [[ ${#PROBLEM_ALBUMS[@]} -eq 0 ]] && {
            echo "No problems anywhere."
            exit 0
        }

        artist_menu
        album_menu || continue
        fix_loop
    done
}

main
