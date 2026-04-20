#!/bin/bash
# DESC: Rebuild metadata.db from raw-metadata.db using awk stream processing

set -euo pipefail

METADATA_DB="${1:-metadata.db}"
RAW_DB="${2:-raw-metadata.db}"

[[ -f "$RAW_DB" ]] || { echo "Missing raw database: $RAW_DB" >&2; exit 1; }

{
    cat <<'SQL'
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;
BEGIN;
DROP TABLE IF EXISTS tracks;
CREATE TABLE tracks (
    id TEXT PRIMARY KEY, playlist_id TEXT NOT NULL, track_number INTEGER NOT NULL,
    title TEXT NOT NULL, artist TEXT NOT NULL, album TEXT NOT NULL,
    thumbnail_url TEXT, downloaded INTEGER DEFAULT 0, tagged INTEGER DEFAULT 0, genre TEXT
);
CREATE INDEX idx_playlist_id ON tracks(playlist_id);
CREATE INDEX idx_track_number ON tracks(track_number);
CREATE INDEX idx_downloaded ON tracks(downloaded);
SQL

    sqlite3 -separator $'\x1f' "$RAW_DB" "
        SELECT track_id, COALESCE(playlist_id, ''), COALESCE(track_number, 0),
               COALESCE(title, ''), COALESCE(artist, ''), COALESCE(album, ''), COALESCE(thumbnail, '')
        FROM raw_tracks WHERE TRIM(COALESCE(track_id, '')) != '';
    " | awk -F '\x1f' -f ~/.bin/ytplm/lib/ytplm_sanitize.awk
    
    echo "COMMIT;"

} | sqlite3 "$METADATA_DB"

echo "Rebuilt: $METADATA_DB"
