#!/usr/bin/env bash
# DESC: Download genre helpers for ytplm
# TAGS: bash, curl, jq, genre, lastfm, ytplm

: <<'DOC'
Genre helpers for ytplm downloads.

Responsibilities:
- fetch album genre from Last.fm
- sanitize returned genre data
- cache genre once per playlist in SQLite
- reuse cached genre on later downloads
DOC

fetch_lastfm_genre() {
    local artist="$1"
    local album="$2"
    local response
    local genre

    [[ -n "${LASTFM_API_KEY:-}" ]] || {
        log_debug "LASTFM_API_KEY is empty; skipping genre lookup"
        return 1
    }

    response="$(
        curl -fsS --get 'https://ws.audioscrobbler.com/2.0/' \
            --data-urlencode "method=album.getinfo" \
            --data-urlencode "api_key=$LASTFM_API_KEY" \
            --data-urlencode "artist=$artist" \
            --data-urlencode "album=$album" \
            --data-urlencode "format=json" \
            2>>"$LOG_FILE"
    )" || {
        log_error "Last.fm genre lookup failed for: $artist - $album"
        return 1
    }

    genre="$(
        jq -r '
            .album.tags.tag
            | if type == "array" and length > 0 then .[0].name
              elif type == "object" then .name
              else empty end
        ' <<< "$response" 2>>"$LOG_FILE"
    )"

    genre="$(sanitize_db_entry "${genre:-}")"

    [[ -n "$genre" ]] || return 1

    printf '%s\n' "$genre"
    return 0
}

ensure_playlist_genre() {
    local playlist_id="$1"
    local artist="$2"
    local album="$3"
    local cached_genre
    local fetched_genre

    cached_genre="$(get_playlist_genre "$playlist_id")"
    if [[ -n "$cached_genre" ]]; then
        printf '%s\n' "$cached_genre"
        return 0
    fi

    fetched_genre="$(fetch_lastfm_genre "$artist" "$album")" || {
        log_debug "No genre fetched for playlist $playlist_id ($artist - $album)"
        return 1
    }

    update_playlist_genre "$playlist_id" "$fetched_genre" || {
        log_error "Failed to cache genre for playlist: $playlist_id"
        return 1
    }

    printf '%s\n' "$fetched_genre"
    return 0
}
