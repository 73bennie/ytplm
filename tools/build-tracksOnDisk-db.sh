#!/bin/bash
# DESC: Build a SQLite DB of opus files found on disk
# TAGS: bash, sqlite, opustags, opus, ytplm

: << 'DOC'
Scans ~/Music for .opus files, reads id/playlist_id tags with opustags,
and stores them in a SQLite database.

Schema:
  tracks_on_disk(
    id TEXT,
    playlist_id TEXT,
    file_path TEXT UNIQUE
  )

Usage:
  build-tracksOnDisk-db.sh
  build-tracksOnDisk-db.sh ~/Music ~/tmp/tracksOnDisk.db
DOC

set -euo pipefail

ROOT="${1:-$HOME/Music}"
DB_PATH="${2:-tracksOnDisk.db}"

tmpfile="$(mktemp)"
trap 'rm -f "$tmpfile"' EXIT

find "$ROOT" -type f -name '*.opus' -print0 |
while IFS= read -r -d '' f; do
    rel="${f#"$ROOT"/}"
    opustags "$f" 2>/dev/null |
    awk -F= -v path="$rel" '
        BEGIN { IGNORECASE=1; id=""; pid="" }
        $1=="track_id"    { id=$2 }
        $1=="id"          { if (id=="") id=$2 }
        $1=="playlist_id" { pid=$2 }
        END {
            if (id != "" || pid != "")
                printf "%s|%s|%s\n", id, pid, path
        }
    '
done > "$tmpfile"

sqlite3 "$DB_PATH" <<SQL
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;

DROP TABLE IF EXISTS tracks_on_disk;

CREATE TABLE tracks_on_disk (
    id TEXT,
    playlist_id TEXT,
    file_path TEXT UNIQUE
);

.mode list
.separator |

.import $tmpfile tracks_on_disk

CREATE INDEX IF NOT EXISTS idx_tracks_on_disk_id
    ON tracks_on_disk(id);

CREATE INDEX IF NOT EXISTS idx_tracks_on_disk_playlist_id
    ON tracks_on_disk(playlist_id);
SQL

echo "Built: $DB_PATH"
echo "Rows:  $(sqlite3 "$DB_PATH" 'SELECT COUNT(*) FROM tracks_on_disk;')"
