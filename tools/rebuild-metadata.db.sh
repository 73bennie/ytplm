#!/bin/bash
# DESC: Robust rebuild using SQL stream for maximum compatibility
set -euo pipefail

# 1. Load Configuration
# Since this script likely lives in ~/.bin/ytplm/bin/ or lib/
# we source the config from the known location on your Zenbook
source "$HOME/.bin/ytplm/lib/config.sh"

# 2. Validate Input
[[ -f "$RAW_DB_PATH" ]] || { 
    echo -e "${RED}Error: Raw database not found at $RAW_DB_PATH${RESET}" >&2 
    exit "$EXIT_FILE_NOT_FOUND" 
}

{
    # 3. Output Schema Header
    cat <<EOF
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;
BEGIN;
DROP TABLE IF EXISTS tracks;
CREATE TABLE tracks (
    id TEXT PRIMARY KEY,
    playlist_id TEXT NOT NULL,
    track_number INTEGER NOT NULL,
    title TEXT NOT NULL,
    artist TEXT NOT NULL,
    album TEXT NOT NULL,
    thumbnail_url TEXT,
    downloaded INTEGER DEFAULT 0,
    tagged INTEGER DEFAULT 0,
    genre TEXT
);
EOF

    # 4. Stream Data via AWK
    # Uses SANITY_AWK variable now defined in config.sh
    sqlite3 -readonly -separator $'\x1f' "$RAW_DB_PATH" \
        "SELECT track_id, COALESCE(playlist_id, ''), COALESCE(track_number, 0), 
                COALESCE(title, ''), COALESCE(artist, ''), COALESCE(album, ''), 
                COALESCE(thumbnail, '') 
         FROM raw_tracks WHERE track_id != '';" | \
        awk -F $'\x1f' -v OFS=$'\x1f' -f "$SANITY_AWK"

    # 5. Output Footer
    cat <<EOF
CREATE INDEX idx_playlist_id ON tracks(playlist_id);
CREATE INDEX idx_track_number ON tracks(track_number);
COMMIT;
EOF

} | sqlite3 "$DB_FULL_PATH"

# 6. Apply manual rules
echo "DEBUG: APPLY_NORM_SCRIPT is set to: '$APPLY_NORM_SCRIPT'"
if [[ -x "$APPLY_NORM_SCRIPT" ]]; then
	echo "APPLYING RULES"
    "$APPLY_NORM_SCRIPT"
fi

echo -e "${GREEN}Rebuild complete: $DB_FULL_PATH${RESET}"
