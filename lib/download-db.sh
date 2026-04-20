#!/usr/bin/env bash
# DESC: Download database helpers for ytplm
# TAGS: bash, sqlite, download, db, ytplm

: <<'DOC'
Download database helpers for ytplm.

Responsibilities:
- read playlist/track metadata needed by downloads
- list playlists eligible for download
- read/write cached genre values
- update downloaded/tagged state in SQLite
DOC

get_playlist_info() {
    local playlist_id="$1"

    sqlite3 -separator '|' "$DB" "
        SELECT artist, album
        FROM tracks
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")'
        LIMIT 1;
    "
}

get_playlist_thumbnail() {
    local playlist_id="$1"

    sqlite3 "$DB" "
        SELECT thumbnail_url
        FROM tracks
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")'
        LIMIT 1;
    "
}

get_playlist_first_track() {
    local playlist_id="$1"

    sqlite3 "$DB" "
        SELECT id
        FROM tracks
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")'
        ORDER BY track_number
        LIMIT 1;
    "
}

get_playlist_track_count() {
    local playlist_id="$1"

    sqlite3 "$DB" "
        SELECT COUNT(*)
        FROM tracks
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")';
    "
}

get_playlist_genre() {
    local playlist_id="$1"

    sqlite3 "$DB" "
        SELECT genre
        FROM tracks
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")'
          AND genre IS NOT NULL
          AND TRIM(genre) != ''
        LIMIT 1;
    "
}

update_playlist_genre() {
    local playlist_id="$1"
    local genre="$2"

    sqlite3 "$DB" "
        UPDATE tracks
        SET genre = '$(sqlite_escape "$genre")'
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")';
    "
}

list_downloadable_playlists() {
    sqlite3 -separator '|' "$DB" "
        SELECT
            playlist_id,
            artist,
            album,
            COUNT(*) AS total_tracks,
            SUM(CASE WHEN downloaded = 0 THEN 1 ELSE 0 END) AS remaining
        FROM tracks
        WHERE artist IS NOT NULL
          AND TRIM(artist) != ''
          AND album IS NOT NULL
          AND TRIM(album) != ''
        GROUP BY playlist_id
        HAVING remaining > 0
           AND COUNT(DISTINCT artist || '|' || album) = 1
        ORDER BY artist COLLATE NOCASE, album COLLATE NOCASE;
    "
}

get_playlist_track_rows() {
    local playlist_id="$1"

    sqlite3 -separator '|' "$DB" "
        SELECT track_number, title, id
        FROM tracks
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")'
          AND downloaded = 0
        ORDER BY track_number;
    "
}

mark_track_downloaded() {
    local track_id="$1"

    sqlite3 "$DB" "
        UPDATE tracks
        SET downloaded = 1
        WHERE id = '$(sqlite_escape "$track_id")';
    "
}

mark_track_tagged() {
    local track_id="$1"

    sqlite3 "$DB" "
        UPDATE tracks
        SET tagged = 1
        WHERE id = '$(sqlite_escape "$track_id")';
    "
}
