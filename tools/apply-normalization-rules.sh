#!/bin/bash
# DESC: Applies TSV rules to metadata.db via SQL Join
source "$HOME/.bin/ytplm/lib/config.sh"

# Use the existing variable from config, but store it locally to avoid readonly conflicts
_RULES_FILE="$NORMALIZE_RULES"
_TARGET_DB="$DB_FULL_PATH"

[[ -f "$_RULES_FILE" ]] || exit 0

sqlite3 "$_TARGET_DB" <<SQL
-- Temporary table for rules
CREATE TEMP TABLE norm_rules (pid TEXT, n_artist TEXT, n_album TEXT);

-- Import using the pipe separator
.mode csv
.separator "|"
.import "$_RULES_FILE" norm_rules

-- Remove header row if it exists
DELETE FROM norm_rules WHERE pid = 'playlist_id';

-- Perform the update
UPDATE tracks
SET 
    artist = norm_rules.n_artist,
    album  = norm_rules.n_album
FROM norm_rules
WHERE tracks.playlist_id = norm_rules.pid;
SQL
