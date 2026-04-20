#!/usr/bin/env bash

[[ -n "${YTPLM_CONFIG_LOADED:-}" ]] && return 0
readonly YTPLM_CONFIG_LOADED=1

# DESC: Shared configuration for ytplm
# TAGS: bash, config, sqlite, ytplm

_CONFIG_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly CONFIG_DIR="$_CONFIG_DIR"
readonly PROJECT_ROOT="$(cd -- "$CONFIG_DIR/.." && pwd)"

# --- Path Configuration ---
readonly BASE_DIR="$PROJECT_ROOT/data"
readonly DB_FILE="metadata.db"
readonly DB_FULL_PATH="$BASE_DIR/$DB_FILE"
readonly DB="$DB_FULL_PATH"
readonly RAW_DB_PATH="${BASE_DIR}/raw-metadata.db"

readonly PLAYLIST_FILE="$BASE_DIR/plist.txt"
readonly LOG_FILE="$BASE_DIR/logfile"
readonly NORMALIZE_RULES="$BASE_DIR/normalization-rules.tsv"

# Script and Asset Paths
readonly SANITY_AWK="${CONFIG_DIR}/ytplm_sanitize.awk"
readonly APPLY_NORM_SCRIPT="${PROJECT_ROOT}/tools/apply-normalization-rules.sh"

# --- Environment & API ---
readonly DOWNLOAD_DIR="$HOME/Music"
readonly LASTFM_API_KEY="b4dae3460a85d9b4b646216a02562bd0"
export SPOTIFY_CLIENT_ID='5faa90302f254fc7b4766f2bac1e5185'
export SPOTIFY_CLIENT_SECRET='12039fb4b6be454f9dce84b637b3b0ed'

# --- UI & Formatting ---
readonly RED="\e[31m"
readonly GREEN="\e[32m"
readonly YELLOW="\e[33m"
readonly BLUE="\e[34m"
readonly CYAN="\e[36m"
readonly RESET="\e[0m"

readonly SCRIPT_NAME="$(basename "$0")"
readonly TRACK_NUMBER_FORMAT="%02d"

# --- Defaults & Exit Codes ---
readonly DEFAULT_PLAYLIST_TITLE="Untitled Playlist"
readonly DEFAULT_TRACK_TITLE="Untitled Track"
readonly DEFAULT_ARTIST="Unknown Artist"
readonly DEFAULT_ALBUM="Unknown Album"

readonly EXIT_SUCCESS=0
readonly EXIT_INVALID_ARGS=1
readonly EXIT_FILE_NOT_FOUND=2
readonly EXIT_DEPENDENCY_MISSING=3
readonly EXIT_DB_ERROR=4
