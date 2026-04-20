#!/bin/bash
# DESC: Rebuild a clean ~/Music2 tree from files in ~/Music using DB-backed IDs
# TAGS: bash, sqlite, ffprobe, jq, ytplm, music, rebuild, dedupe, filesystem
: << 'DOC'
Walk ~/Music recursively, newest files first, and rebuild a canonical library in
~/Music2 using the ytplm database as the source of truth.

For each .opus file:
  - read track_id tag (fallback: id)
  - if no id tag, leave file in ~/Music
  - if id not found in DB, leave file in ~/Music
  - if id found in DB, build canonical target path in ~/Music2:
      ~/Music2/Artist/Album/NN - Title.opus
  - if target does not exist, move file there
  - if target already exists, leave file in ~/Music

This naturally deduplicates by canonical target path. Files that cannot be
resolved, or that collide with an existing target, remain in ~/Music.

Behavior:
  - verbose output
  - newest files first by mtime
  - no overwrite
  - uses the real sanitize_filename() from ytplm lib/common.sh

Usage:
  rebuild-music2.sh
  rebuild-music2.sh --dry-run
  rebuild-music2.sh --src ~/Music --dst ~/Music2
  rebuild-music2.sh --db ~/.bin/ytplm/data/metadata.db
DOC

set -euo pipefail

source "$HOME/.bin/ytplm/lib/common.sh"

SRC_DIR="$HOME/Music"
DST_DIR="$HOME/Music2"
DB="$HOME/.bin/ytplm/data/metadata.db"
DRY_RUN=0
LOG_FILE="$HOME/.bin/ytplm/rebuild-music2.log"

usage() {
    sed -n '/^: << '\''DOC'\''$/,/^DOC$/p' "$0" | sed '1d;$d'
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'Missing command: %s\n' "$1" >&2
        exit 1
    }
}

log() {
    printf '%s\n' "$*" | tee -a "$LOG_FILE"
}

sql_escape() {
    printf "%s" "$1" | sed "s/'/''/g"
}

get_tag_field() {
    local file="$1"
    local field="$2"

    ffprobe -v quiet -print_format json -show_streams "$file" |
        jq -r --arg field "$field" '
            first(.streams[]? | select(.codec_type=="audio") | .tags[$field]) // ""
        '
}

resolve_track_id() {
    local file="$1"
    local id

    id="$(get_tag_field "$file" track_id)"
    [[ -n "$id" ]] || id="$(get_tag_field "$file" id)"
    printf '%s\n' "$id"
}

move_or_report() {
    local src="$1"
    local dst="$2"

    if [[ "$DRY_RUN" -eq 1 ]]; then
        log "[MOVE] $src -> $dst"
        return 0
    fi

    mkdir -p -- "$(dirname "$dst")"
    mv -- "$src" "$dst"
    log "[MOVE] $src -> $dst"
}

main() {
    local file_count=0
    local moved_count=0
    local missing_id_count=0
    local not_in_db_count=0
    local collision_count=0
    local error_count=0

    local file
    local track_id
    local db_row
    local track_number
    local title
    local artist
    local album
    local safe_artist
    local safe_album
    local safe_title
    local target

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            --src)
                SRC_DIR="${2:?Missing value for --src}"
                shift 2
                ;;
            --dst)
                DST_DIR="${2:?Missing value for --dst}"
                shift 2
                ;;
            --db)
                DB="${2:?Missing value for --db}"
                shift 2
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                printf 'Unknown option: %s\n' "$1" >&2
                exit 1
                ;;
        esac
    done

    need_cmd ffprobe
    need_cmd jq
    need_cmd sqlite3
    need_cmd find
    need_cmd sort
    need_cmd realpath

    [[ -d "$SRC_DIR" ]] || { printf 'Source dir not found: %s\n' "$SRC_DIR" >&2; exit 1; }
    [[ -f "$DB" ]] || { printf 'Database not found: %s\n' "$DB" >&2; exit 1; }

    : > "$LOG_FILE"

    log "[INFO] Source:   $SRC_DIR"
    log "[INFO] Target:   $DST_DIR"
    log "[INFO] DB:       $DB"
    log "[INFO] Log:      $LOG_FILE"
    [[ "$DRY_RUN" -eq 1 ]] && log "[INFO] Mode:     dry-run" || log "[INFO] Mode:     move"
    log "[INFO] Starting rebuild..."

    while IFS= read -r -d '' file; do
        file_count=$((file_count + 1))
        log "[FILE] $file"

        track_id="$(resolve_track_id "$file")"

        if [[ -z "$track_id" ]]; then
            missing_id_count=$((missing_id_count + 1))
            log "  [SKIP] missing id tag"
            continue
        fi

        db_row="$(sqlite3 -separator '|' "$DB" "
            SELECT track_number, title, artist, album
            FROM tracks
            WHERE id = '$(sql_escape "$track_id")'
            LIMIT 1;
        ")"

        if [[ -z "$db_row" ]]; then
            not_in_db_count=$((not_in_db_count + 1))
            log "  [SKIP] id not found in DB: $track_id"
            continue
        fi

        IFS='|' read -r track_number title artist album <<< "$db_row"

        if [[ -z "${track_number:-}" || -z "${title:-}" || -z "${artist:-}" || -z "${album:-}" ]]; then
            error_count=$((error_count + 1))
            log "  [ERROR] incomplete DB row for id: $track_id"
            continue
        fi

        safe_artist="$(sanitize_filename "$artist")"
        safe_album="$(sanitize_filename "$album")"
        safe_title="$(sanitize_filename "$title")"

        target="$DST_DIR/$safe_artist/$safe_album/$(printf '%02d - %s.opus' "$track_number" "$safe_title")"

        if [[ -e "$target" ]]; then
            collision_count=$((collision_count + 1))
            log "  [SKIP] target exists: $target"
            continue
        fi

        if move_or_report "$file" "$target"; then
            moved_count=$((moved_count + 1))
        else
            error_count=$((error_count + 1))
            log "  [ERROR] failed to move"
        fi
    done < <(
        find "$SRC_DIR" -type f -name '*.opus' -printf '%T@|%p\0' |
        sort -z -t '|' -k1,1nr |
        while IFS= read -r -d '' line; do
            printf '%s\0' "${line#*|}"
        done
    )

    log
    log "[DONE] Rebuild complete."
    log "[DONE] Scanned:          $file_count"
    log "[DONE] Moved:            $moved_count"
    log "[DONE] Missing id:       $missing_id_count"
    log "[DONE] Not in DB:        $not_in_db_count"
    log "[DONE] Target exists:    $collision_count"
    log "[DONE] Errors:           $error_count"
    log "[DONE] Left in source:   $((missing_id_count + not_in_db_count + collision_count + error_count))"
}

main "$@"
