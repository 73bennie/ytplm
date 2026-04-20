#!/usr/bin/env bash
# DESC: Download orchestration for ytplm
# TAGS: bash, download, orchestration, ytplm

: <<'DOC'
Download orchestration module for ytplm.

Responsibilities:
- coordinate playlist download flow
- rely on specialized helpers for DB, genre, tagging, and UI
- expose download_main and download_playlist_by_id
DOC

download_playlist_by_id() {
    local playlist_id="$1"
    local artist
    local album
    local genre=""
    local safe_artist
    local safe_album
    local cover_dir
    local total_tracks

    IFS='|' read -r artist album <<< "$(get_playlist_info "$playlist_id")"

    if [[ -z "${artist:-}" || -z "${album:-}" ]]; then
        log_error "Could not resolve artist/album for playlist: $playlist_id"
        return 1
    fi

    safe_artist="$(sanitize_filename "$artist")"
    safe_album="$(sanitize_filename "$album")"

    ensure_download_dirs "$artist" "$album" "$safe_artist" "$safe_album" || return 1

    cover_dir="$DOWNLOAD_DIR/$safe_artist/$safe_album"

    log_info "$YELLOW" "
Downloading:
$artist
$album"

    if genre="$(ensure_playlist_genre "$playlist_id" "$artist" "$album")"; then
        echo "✓ Genre: $genre"
    else
        echo "• Genre: unavailable"
        genre=""
    fi

    ensure_album_art "$playlist_id" "$cover_dir"

    total_tracks="$(get_playlist_track_count "$playlist_id")"

    while IFS='|' read -r track_number title track_id; do
        local safe_title
        local filename

        printf "${GREEN}[%02d/%s]${RESET} %s\n" "$track_number" "$total_tracks" "$title"

        safe_title="$(sanitize_filename "$title")"
        filename="$DOWNLOAD_DIR/$safe_artist/$safe_album/$(printf "%02d - %s.opus" "$track_number" "$safe_title")"

        if reconcile_existing_file "$filename" "$track_id" "$title" "$artist" "$album" "$genre" "$playlist_id"; then
            continue
        fi

        if ! download_track_file "$track_id" "$filename"; then
            log_error "Download failed for track: $title ($track_id)"
            echo "An error occurred. Check $LOG_FILE for details."
            continue
        fi

        if [[ -s "$filename" ]]; then
            mark_track_downloaded "$track_id"

            if ! tag_opus_file "$filename" "$title" "$artist" "$album" "$genre" "$track_id" "$playlist_id"; then
                log_error "Tagging failed for track: $title ($track_id)"
            fi
        else
            [[ -f "$filename" ]] && rm -f "$filename"
            log_error "Downloaded file missing or empty: $filename"
        fi
    done < <(get_playlist_track_rows "$playlist_id")

    return 0
}

download_main() {
    local download_all=false
    local -a selected_ids=()

    ensure_environment || return $?
    validate_download_dependencies || return $?

    case "${1:-}" in
        --all|-a)
            download_all=true
            shift
            ;;
    esac

    if [[ "$download_all" == true ]]; then
        local playlists
        local pid
        local artist
        local album
        local total
        local remaining

        playlists="$(list_downloadable_playlists)"

        if [[ -z "$playlists" ]]; then
            echo -e "${RED}No playlists available for download.${RESET}"
            return 0
        fi

        while IFS='|' read -r pid artist album total remaining; do
            selected_ids+=("$pid")
        done <<< "$playlists"

        echo
        echo "Auto mode: downloading ALL available playlists"
    else
        prompt_for_playlist_selection selected_ids || return 0
    fi

    for playlist_id in "${selected_ids[@]}"; do
        download_playlist_by_id "$playlist_id"
    done

    return "${EXIT_SUCCESS:-0}"
}
