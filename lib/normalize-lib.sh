#!/usr/bin/env bash
# DESC: Playlist normalization helpers for ytplm
# TAGS: bash, sqlite, normalize, ytplm

: <<'DOC'
Normalization module for ytplm.

Purpose:
- Identify playlists with inconsistent artist/album metadata.
- Allow the user to choose or enter correct values.
- Update all tracks in the chosen playlist in metadata.db.
- Save unique normalization rules for future rebuilds.
DOC

source "$HOME/.bin/ytplm/lib/functions.sh"
## # Get the absolute path of the directory where this script lives
## # Since this is in lib/, the project root is one level up
## _LIB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
## _PROJ_ROOT="$(dirname "$_LIB_DIR")"
## 
## # Define paths relative to that root
## # These will now work regardless of where you install the project
## _DB_PATH="${_PROJ_ROOT}/data/metadata.db"
## _RAW_DB_PATH="${_PROJ_ROOT}/data/raw-metadata.db"
## _RULES_FILE="${_PROJ_ROOT}/data/normalization-rules.tsv"
## _LOG_DIR="${_PROJ_ROOT}/logs"

list_inconsistent_playlists() {
    sqlite3 -readonly "$DB_FULL_PATH" "
        SELECT
            playlist_id,
            GROUP_CONCAT(DISTINCT artist),
            GROUP_CONCAT(DISTINCT album),
            MAX(CASE WHEN artist = '[unknown]' OR album = '[unknown]' THEN 1 ELSE 0 END) as has_unknown
        FROM tracks
        GROUP BY playlist_id
        HAVING COUNT(DISTINCT (artist || '|' || album)) > 1 
           OR has_unknown = 1;
    " | while IFS='|' read -r id artists albums has_unknown; do
        local display_artist=$(echo "$artists" | tr ',' '\n' | grep -v '\[unknown\]' | head -n 1)
        local display_album=$(echo "$albums" | tr ',' '\n' | grep -v '\[unknown\]' | head -n 1)

        [[ -z "$display_artist" ]] && display_artist="[unknown]"
        [[ -z "$display_album" ]] && display_album="[unknown]"

        local label="$display_artist - $display_album"
        [[ "$has_unknown" -eq 1 ]] && label="$label (!)"

        echo "$id|$label"
    done 
    # REMOVED: | tee "$NORMALIZE_RULES"
}

normalize_playlist_id() {
    local pid="$1"
    local artist album combo selection confirm
    local sel_artist="" sel_album=""
    local raw_input_artist="" raw_input_album=""
    local escaped_artist escaped_album
    local raw_title="" display_artist display_album
    local -a combos
    local raw_db=""
    local norm_rules_file="${DATA_DIR:-$PROJECT_ROOT/data}/normalization-rules.tsv"

    # Identify Raw DB for context
    raw_db="${RAW_DB:-${DATA_DIR:-$PROJECT_ROOT/data}/raw-metadata.db}"

    if [[ -f "$raw_db" ]]; then
        raw_title="$(sqlite3 -readonly "$raw_db" "
            SELECT title FROM raw_playlists WHERE playlist_id = '$(sqlite_escape "$pid")' LIMIT 1;
        " 2>/dev/null)"
    fi

    echo -e "\nUnique artist/album combinations for playlist $pid:\n" >&2
    [[ -n "${raw_title:-}" ]] && echo -e "Raw playlist title: ${CYAN}$raw_title${RESET}\n" >&2

    mapfile -t combos < <(sqlite3 -readonly "$DB" "
        SELECT DISTINCT COALESCE(artist, '') || '|' || COALESCE(album, '')
        FROM tracks WHERE playlist_id = '$(sqlite_escape "$pid")';
    ")

    if [[ "${#combos[@]}" -eq 0 ]]; then
        echo -e "${YELLOW}No track rows found for playlist ${pid}.${RESET}"
        return 1
    fi

    for i in "${!combos[@]}"; do
        artist="$(cut -d'|' -f1 <<< "${combos[$i]}")"
        album="$(cut -d'|' -f2 <<< "${combos[$i]}")"
        display_artist="${artist:-[blank artist]}"
        display_album="${album:-[blank album]}"
        printf "%2d) %s — %s\n" "$((i + 1))" "$display_artist" "$display_album"
    done

    echo " C) Enter custom artist and album"
    echo " 0) Cancel"

    while true; do
        echo -ne "\nChoose correct combination (number, C for custom, or 0 to cancel): "
        read -r selection

        if [[ "$selection" == "0" ]]; then
            echo -e "${YELLOW}Cancelled.${RESET}"
            return 0
        elif [[ "$selection" =~ ^[0-9]+$ ]] && (( selection >= 1 && selection <= ${#combos[@]} )); then
            combo="${combos[$((selection - 1))]}"
            sel_artist="$(cut -d'|' -f1 <<< "$combo")"
            sel_album="$(cut -d'|' -f2 <<< "$combo")"
            [[ -z "${sel_artist//[[:space:]]/}" || -z "${sel_album//[[:space:]]/}" ]] && { echo "Blanks detected. Use C."; continue; }
            break
	elif [[ "$selection" =~ ^[Cc]$ ]]; then
            echo -ne "Enter custom artist: "; read -r raw_input_artist
            echo -ne "Enter custom album: "; read -r raw_input_album
            
            # Check if function exists, otherwise fallback to raw input
            if declare -f sanitize_db_entry > /dev/null; then
                sel_artist="$(sanitize_db_entry "$raw_input_artist")"
                sel_album="$(sanitize_db_entry "$raw_input_album")"
            else
                echo -e "${RED}Warning: sanitize_db_entry not found. Using raw input.${RESET}"
                sel_artist="$raw_input_artist"
                sel_album="$raw_input_album"
            fi
            
            echo -e "\n${CYAN}Sanitized version for review:${RESET}"
            echo -e "  Artist: ${YELLOW}$sel_artist${RESET}"
            echo -e "  Album:  ${YELLOW}$sel_album${RESET}"
            
            echo -ne "\nIs this correct? (y/n): "
            read -r confirm
            [[ "$confirm" =~ ^[Yy]$ ]] && break || echo "Retrying..."

        else
            echo -e "${RED}Invalid selection.${RESET}"
        fi
    done

    # 1. Update active database immediately
    escaped_artist="$(sqlite_escape "$sel_artist")"
    escaped_album="$(sqlite_escape "$sel_album")"
    sqlite3 "$DB" "UPDATE tracks SET artist='$escaped_artist', album='$escaped_album' WHERE playlist_id='$(sqlite_escape "$pid")';"

    # 2. Update persistent rules file (Deduplicate)
    local tmp_rules=$(mktemp)
    if [[ -f "$norm_rules_file" ]]; then
        grep -v "^${pid}|" "$norm_rules_file" > "$tmp_rules"
    else
        echo "playlist_id|artist|album" > "$tmp_rules"
    fi
    printf '%s|%s|%s\n' "$pid" "$sel_artist" "$sel_album" >> "$tmp_rules"
    mv "$tmp_rules" "$norm_rules_file"

    echo -e "${GREEN}Done. Rule saved and applied.${RESET}"
}

normalize_main() {
    local pick chosen_id entries
    ensure_environment || return $?
    echo -e "${CYAN}=== Normalize Playlist Artist/Album ===${RESET}\n"

    mapfile -t entries < <(list_inconsistent_playlists)
    [[ "${#entries[@]}" -eq 0 ]] && { echo -e "${GREEN}All playlists normalized.${RESET}"; return 0; }

    for i in "${!entries[@]}"; do
        printf "%2d) %s • %s\n" "$((i + 1))" "${entries[$i]%%|*}" "${entries[$i]#*|}"
    done

    while true; do
        echo -ne "\nChoose playlist (0 to return): "; read -r pick
        if [[ "$pick" == "0" ]]; then return 0
        elif [[ "$pick" =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= ${#entries[@]} )); then
            chosen_id="${entries[$((pick - 1))]%%|*}"
            normalize_playlist_id "$chosen_id"
            return $?
        fi
    done
}
