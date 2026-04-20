#!/usr/bin/env bash
# DESC: Common shared helpers for ytplm
# TAGS: bash, logging, sqlite, helpers, ytplm

: <<'DOC'
Common shared helpers used across ytplm modules.

Provides:
- log_info
- log_error
- log_debug
- sqlite_escape
- sanitize_db_entry
- sanitize_filename
DOC

log_info() {
    local color="$1"
    shift
    echo -e "${color}[INFO] $*${RESET}"
}

log_error() {
    echo "[ERROR] $*" >&2
    echo "[ERROR] $*" >> "$LOG_FILE"
}

log_debug() {
    echo "[DEBUG] $*" >> "$LOG_FILE"
}

sqlite_escape() {
    local input="$1"
    printf '%s\n' "$input" | sed "s/'/''/g" | tr -d '\0'
}

sanitize_db_entry() {
    local input="$1"
    printf '%s' "$input" |
        tr -d '\000' |
        sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//'
}

sanitize_filename() {
    local input="$1"

    printf '%s' "$input" |
        tr -d '\000' |
        sed '
            s#[/\\:*?"<>|]# #g
            s/[[:cntrl:]]//g
            s/[[:space:]]\+/ /g
            s/^ *//
            s/ *$//
            s/[ .-]*$//
            s/^[ .-]*//
        '
}
