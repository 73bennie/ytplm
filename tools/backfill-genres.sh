#!/usr/bin/env bash
# DESC: Backfill missing genres in ytplm from Last.fm
# TAGS: bash, sqlite, ytplm, lastfm, genre

: <<'DOC'
Backfill missing album genres in the ytplm metadata database using Last.fm.

Behavior:
- Finds distinct artist/album pairs where genre is empty
- Calls Last.fm album.getinfo for each pair
- Extracts the first tag name, if present
- Updates all matching rows in tracks
- Sleeps briefly between requests to avoid rate limiting

Usage:
  backfill-genres.sh

Dependencies:
- sqlite3
- curl
- jq
DOC

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
DB="$PROJECT_ROOT/data/metadata.db"

source "$PROJECT_ROOT/lib/config.sh"
source "$PROJECT_ROOT/lib/common.sh"

die() {
    echo "[ERROR] $*" >&2
    exit 1
}

info() {
    echo "[INFO] $*"
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

fetch_lastfm_genre() {
    local artist="$1"
    local album="$2"
    local response
    local genre

    response="$(
        curl -fsS --get 'https://ws.audioscrobbler.com/2.0/' \
            --data-urlencode "method=album.getinfo" \
            --data-urlencode "api_key=$LASTFM_API_KEY" \
            --data-urlencode "artist=$artist" \
            --data-urlencode "album=$album" \
            --data-urlencode "format=json"
    )" || return 1

    genre="$(
        jq -r '
            if (.album? | type) != "object" then
                empty
            elif (.album.tags? | type) != "object" then
                empty
            elif (.album.tags.tag? | type) == "array" then
                .album.tags.tag[0].name // empty
            elif (.album.tags.tag? | type) == "object" then
                .album.tags.tag.name // empty
            else
                empty
            end
        ' <<< "$response" 2>/dev/null
    )"

    genre="$(sanitize_db_entry "${genre:-}")"
    [[ -n "$genre" ]] || return 1

    printf '%s\n' "$genre"
}

main() {
    require_command sqlite3
    require_command curl
    require_command jq

    [[ -f "$DB" ]] || die "Database not found: $DB"
    [[ -n "${LASTFM_API_KEY:-}" ]] || die "LASTFM_API_KEY is empty"

    local total
    total="$(
        sqlite3 "$DB" "
            SELECT COUNT(*)
            FROM (
                SELECT DISTINCT artist, album
                FROM tracks
                WHERE (genre IS NULL OR TRIM(genre) = '')
                  AND artist IS NOT NULL AND TRIM(artist) != ''
                  AND album  IS NOT NULL AND TRIM(album)  != ''
            );
        "
    )"

    info "Artist/album pairs needing genre lookup: $total"
    [[ "$total" -gt 0 ]] || exit 0

    local n=0
    local found=0
    local not_found=0
    local artist
    local album
    local genre

    while IFS='|' read -r artist album; do
        n=$((n + 1))
        printf '[%d/%d] %s - %s\n' "$n" "$total" "$artist" "$album"

        if genre="$(fetch_lastfm_genre "$artist" "$album")"; then
            sqlite3 "$DB" "
                UPDATE tracks
                SET genre = '$(sqlite_escape "$genre")'
                WHERE artist = '$(sqlite_escape "$artist")'
                  AND album  = '$(sqlite_escape "$album")'
                  AND (genre IS NULL OR TRIM(genre) = '');
            "
            echo "  -> $genre"
            found=$((found + 1))
        else
            echo "  -> no usable genre returned"
            not_found=$((not_found + 1))
        fi

        sleep 0.25
    done < <(
        sqlite3 -separator '|' "$DB" "
            SELECT DISTINCT artist, album
            FROM tracks
            WHERE (genre IS NULL OR TRIM(genre) = '')
              AND artist IS NOT NULL AND TRIM(artist) != ''
              AND album  IS NOT NULL AND TRIM(album)  != ''
            ORDER BY artist COLLATE NOCASE, album COLLATE NOCASE;
        "
    )

    info "Done"
    info "Found genres: $found"
    info "No usable genre returned: $not_found"

    sqlite3 "$DB" "
        SELECT COUNT(*)
        FROM tracks
        WHERE genre IS NOT NULL AND TRIM(genre) != '';
    " | xargs -I{} echo "[INFO] Tracks with genre populated: {}"
}

main "$@"
