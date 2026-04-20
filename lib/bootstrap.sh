#!/usr/bin/env bash
# DESC: Bootstrap ytplm runtime environment
# TAGS: bash, sqlite3, setup, bootstrap, ytplm

: <<'DOC'
Ensures the ytplm runtime environment exists and is usable.

What it does:
- Loads config.sh if needed
- Verifies required dependencies for bootstrap
- Creates required directories/files
- Initializes the SQLite database schema if missing

Primary function:
- ensure_environment

Compatibility alias:
- initialize_environment

Intended use:
source "lib/config.sh"
source "lib/bootstrap.sh"
ensure_environment
DOC

# Load config if this file is sourced standalone and the caller has not done so.
if [[ -z "${YTPLM_CONFIG_LOADED:-}" ]]; then
    _BOOTSTRAP_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
    source "${_BOOTSTRAP_DIR}/config.sh"
fi

bootstrap_info() {
    echo -e "${CYAN}[INFO] $*${RESET}"
}

bootstrap_warn() {
    echo -e "${YELLOW}[WARN] $*${RESET}"
}

bootstrap_error() {
    echo -e "${RED}Error:${RESET} $*" >&2
}

require_command() {
    local cmd="$1"

    if ! command -v "$cmd" >/dev/null 2>&1; then
        bootstrap_error "Required command not found: $cmd"
        return 1
    fi
}

ensure_directories() {
    mkdir -p "$BASE_DIR" || {
        bootstrap_error "Failed to create base directory: $BASE_DIR"
        return 1
    }
}

ensure_files() {
    local playlist_file="${PLAYLIST_FILE:-$BASE_DIR/plist.txt}"

    if [[ ! -f "$playlist_file" ]]; then
        : > "$playlist_file" || {
            bootstrap_error "Failed to create playlist file: $playlist_file"
            return 1
        }
    fi

    if [[ ! -f "$LOG_FILE" ]]; then
        : > "$LOG_FILE" || {
            bootstrap_error "Failed to create log file: $LOG_FILE"
            return 1
        }
    fi
}

initialize_database() {
    if ! sqlite3 "$DB_FULL_PATH" <<'EOF'
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS tracks (
    id TEXT PRIMARY KEY,
    playlist_id TEXT NOT NULL,
    downloaded INTEGER DEFAULT 0,
    tagged INTEGER DEFAULT 0,
    genre TEXT,
    track_number INTEGER NOT NULL,
    artist TEXT NOT NULL,
    album TEXT NOT NULL,
    title TEXT NOT NULL,
    thumbnail_url TEXT
);

CREATE INDEX IF NOT EXISTS idx_playlist_id ON tracks(playlist_id);
CREATE INDEX IF NOT EXISTS idx_track_number ON tracks(track_number);
CREATE INDEX IF NOT EXISTS idx_downloaded ON tracks(downloaded);
EOF
    then
        bootstrap_error "Failed to initialize database: $DB_FULL_PATH"
        return "${EXIT_DB_ERROR:-4}"
    fi
}

ensure_environment() {
    require_command sqlite3 || return "${EXIT_DEPENDENCY_MISSING:-3}"

    ensure_directories || return $?
    ensure_files || return $?
    initialize_database || return $?

    return "${EXIT_SUCCESS:-0}"
}

# Compatibility alias for older scripts that may call this name.
initialize_environment() {
    ensure_environment
}
