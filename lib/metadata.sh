#!/usr/bin/env bash
# DESC: Metadata fetching and database update logic for ytplm
# TAGS: bash, yt-dlp, jq, sqlite, metadata, ytplm

: <<'DOC'
Metadata feature module for ytplm.

Responsibilities:
- parse URL/file inputs
- detect playlist vs single-track URLs
- fetch metadata with yt-dlp
- cache raw playlist/track JSON in a separate SQLite DB
- parse metadata with jq
- insert/update track rows in SQLite

Expected callers:
- source config.sh
- source bootstrap.sh
- source common.sh
- source metadata.sh
- call get_metadata_main "$@"
DOC

RAW_DB_DEFAULT_SUFFIX="raw-metadata.db"
FORCE_REFRESH=0

get_raw_db_path() {
    if [[ -n "${RAW_DB:-}" ]]; then
        printf '%s\n' "$RAW_DB"
        return 0
    fi

    if [[ -n "${DATA_DIR:-}" ]]; then
        printf '%s\n' "$DATA_DIR/$RAW_DB_DEFAULT_SUFFIX"
        return 0
    fi

    if [[ -n "${PROJECT_ROOT:-}" ]]; then
        printf '%s\n' "$PROJECT_ROOT/data/$RAW_DB_DEFAULT_SUFFIX"
        return 0
    fi

    printf '%s\n' "$HOME/.local/share/ytplm/$RAW_DB_DEFAULT_SUFFIX"
}

init_raw_metadata_db() {
    local raw_db
    raw_db="$(get_raw_db_path)"

    mkdir -p "$(dirname "$raw_db")" || {
        log_error "Failed to create raw metadata DB directory: $(dirname "$raw_db")"
        return 1
    }

    if ! sqlite3 "$raw_db" <<'SQL'
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;

CREATE TABLE IF NOT EXISTS raw_playlists (
    playlist_id TEXT PRIMARY KEY,
    fetched_at TEXT NOT NULL,
    source_url TEXT NOT NULL,
    title TEXT,
    track_count INTEGER,
    yt_dlp_version TEXT,
    json TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS raw_tracks (
    track_id TEXT PRIMARY KEY,
    fetched_at TEXT NOT NULL,
    source_url TEXT NOT NULL,
    playlist_id TEXT,
    track_number INTEGER,
    title TEXT,
    artist TEXT,
    album TEXT,
    release_date TEXT,
    duration INTEGER,
    thumbnail TEXT,
    yt_dlp_version TEXT,
    json TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_raw_tracks_playlist_id ON raw_tracks(playlist_id);
CREATE INDEX IF NOT EXISTS idx_raw_tracks_artist ON raw_tracks(artist);
CREATE INDEX IF NOT EXISTS idx_raw_tracks_album ON raw_tracks(album);
CREATE INDEX IF NOT EXISTS idx_raw_tracks_release_date ON raw_tracks(release_date);
SQL
    then
        log_error "Failed to initialize raw metadata DB: $raw_db"
        return 1
    fi

    RAW_DB="$raw_db"
}

get_cached_playlist_json() {
    local playlist_id="$1"
    local raw_db
    raw_db="$(get_raw_db_path)"

    [[ -f "$raw_db" ]] || return 1

    sqlite3 "$raw_db" "
        SELECT json
        FROM raw_playlists
        WHERE playlist_id = '$(sqlite_escape "$playlist_id")';
    "
}

get_cached_track_json() {
    local track_id="$1"
    local raw_db
    raw_db="$(get_raw_db_path)"

    [[ -f "$raw_db" ]] || return 1

    sqlite3 "$raw_db" "
        SELECT json
        FROM raw_tracks
        WHERE track_id = '$(sqlite_escape "$track_id")';
    "
}

save_playlist_json() {
    local playlist_id="$1"
    local source_url="$2"
    local json="$3"
    local fetched_at title track_count yt_dlp_version
    local raw_db

    raw_db="$(get_raw_db_path)"
    fetched_at="$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
    title="$(extract_json_field "$json" "title" "")"
    track_count="$(jq -r '(.entries | length) // 0' <<< "$json" 2>>"$LOG_FILE")"
    yt_dlp_version="$(jq -r '._version.version // ""' <<< "$json" 2>>"$LOG_FILE")"

    if ! sqlite3 "$raw_db" <<EOF_SQL
INSERT OR REPLACE INTO raw_playlists (
    playlist_id,
    fetched_at,
    source_url,
    title,
    track_count,
    yt_dlp_version,
    json
) VALUES (
    '$(sqlite_escape "$playlist_id")',
    '$(sqlite_escape "$fetched_at")',
    '$(sqlite_escape "$source_url")',
    '$(sqlite_escape "$title")',
    ${track_count:-0},
    '$(sqlite_escape "$yt_dlp_version")',
    '$(sqlite_escape "$json")'
);
EOF_SQL
    then
        log_error "Failed to save raw playlist JSON: $playlist_id"
        return 1
    fi
}

save_track_json() {
    local track_id="$1"
    local source_url="$2"
    local playlist_id="$3"
    local track_number="$4"
    local json="$5"
    local fetched_at title artist album release_date duration thumbnail yt_dlp_version
    local raw_db

    raw_db="$(get_raw_db_path)"
    fetched_at="$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
    title="$(extract_json_field "$json" "title" "")"
    artist="$(extract_json_field "$json" "artist" "")"
    album="$(extract_json_field "$json" "album" "")"
    release_date="$(extract_json_field "$json" "release_date" "")"
    duration="$(jq -r '.duration // 0' <<< "$json" 2>>"$LOG_FILE")"
    thumbnail="$(extract_json_field "$json" "thumbnail" "")"
    yt_dlp_version="$(jq -r '._version.version // ""' <<< "$json" 2>>"$LOG_FILE")"

    if ! sqlite3 "$raw_db" <<EOF_SQL
INSERT OR REPLACE INTO raw_tracks (
    track_id,
    fetched_at,
    source_url,
    playlist_id,
    track_number,
    title,
    artist,
    album,
    release_date,
    duration,
    thumbnail,
    yt_dlp_version,
    json
) VALUES (
    '$(sqlite_escape "$track_id")',
    '$(sqlite_escape "$fetched_at")',
    '$(sqlite_escape "$source_url")',
    '$(sqlite_escape "$playlist_id")',
    ${track_number:-0},
    '$(sqlite_escape "$title")',
    '$(sqlite_escape "$artist")',
    '$(sqlite_escape "$album")',
    '$(sqlite_escape "$release_date")',
    ${duration:-0},
    '$(sqlite_escape "$thumbnail")',
    '$(sqlite_escape "$yt_dlp_version")',
    '$(sqlite_escape "$json")'
);
EOF_SQL
    then
        log_error "Failed to save raw track JSON: $track_id"
        return 1
    fi
}

is_playlist_url() {
    local url="$1"

    if [[ "$url" == *"list="* ]]; then
        return 0
    fi

    if [[ "$url" =~ ^[A-Za-z0-9_-]{20,}$ ]]; then
        return 0
    fi

    return 1
}

normalize_playlist_url() {
    local input="$1"
    local playlist_id

    if [[ "$input" == *"music.youtube.com"* ]] && [[ "$input" == *"list="* ]]; then
        echo "$input"
        return 0
    fi

    if [[ "$input" =~ ^[A-Za-z0-9_-]{20,}$ ]]; then
        echo "https://music.youtube.com/playlist?list=$input"
        return 0
    fi

    if [[ "$input" == *"youtube.com"* ]] && [[ "$input" == *"list="* ]]; then
        playlist_id=$(echo "$input" | grep -oP 'list=\K[^&]+')
        if [[ -n "$playlist_id" ]]; then
            echo "https://music.youtube.com/playlist?list=$playlist_id"
            return 0
        fi
    fi

    log_error "Invalid playlist URL or ID format: $input"
    return 1
}

extract_playlist_id() {
    local input="$1"
    local playlist_id

    if [[ "$input" =~ ^[A-Za-z0-9_-]{20,}$ ]]; then
        echo "$input"
        return 0
    fi

    if [[ "$input" == *"list="* ]]; then
        playlist_id=$(echo "$input" | grep -oP 'list=\K[^&]+') || {
            log_error "Invalid playlist URL format: $input"
            return 1
        }

        [[ -n "$playlist_id" ]] || {
            log_error "Could not extract playlist ID from: $input"
            return 1
        }

        echo "$playlist_id"
        return 0
    fi

    log_error "Invalid playlist URL or ID format: $input"
    return 1
}

validate_metadata_dependencies() {
    local missing=0

    if ! command -v yt-dlp >/dev/null 2>&1; then
        log_error "Required command not found: yt-dlp"
        missing=1
    fi

    if ! command -v jq >/dev/null 2>&1; then
        log_error "Required command not found: jq"
        missing=1
    fi

    if [[ "$missing" -ne 0 ]]; then
        return "${EXIT_DEPENDENCY_MISSING:-3}"
    fi

    return 0
}

fetch_playlist_metadata() {
    local url="$1"
    local playlist_id="$2"
    local metadata

    if [[ "${FORCE_REFRESH:-0}" -eq 0 ]]; then
        metadata="$(get_cached_playlist_json "$playlist_id")"
        if [[ -n "$metadata" ]]; then
            log_debug "Using cached playlist metadata for: $playlist_id"
            echo "$metadata"
            return 0
        fi
    fi

    log_debug "Fetching playlist metadata for: $url"

    metadata=$(yt-dlp --cookies-from-browser chrome --flat-playlist --dump-single-json "$url" 2>>"$LOG_FILE") || {
        log_error "Failed to fetch playlist metadata for: $url"
        return 1
    }

    save_playlist_json "$playlist_id" "$url" "$metadata" || return 1
    echo "$metadata"
}

fetch_track_metadata() {
    local track_id="$1"
    local playlist_id="$2"
    local track_number="$3"
    local metadata
    local source_url="https://www.youtube.com/watch?v=${track_id}"

    if [[ "${FORCE_REFRESH:-0}" -eq 0 ]]; then
        metadata="$(get_cached_track_json "$track_id")"
        if [[ -n "$metadata" ]]; then
            log_debug "Using cached track metadata for: $track_id"
            echo "$metadata"
            return 0
        fi
    fi

    log_debug "Fetching track metadata for: $track_id"

    metadata=$(yt-dlp --cookies-from-browser chrome --dump-json "$source_url" 2>>"$LOG_FILE") || {
        log_error "Failed to fetch track metadata for: $track_id"
        return 1
    }

    if ! echo "$metadata" | jq empty 2>/dev/null; then
        log_error "Invalid JSON response for track: $track_id"
        return 1
    fi

    save_track_json "$track_id" "$source_url" "$playlist_id" "$track_number" "$metadata" || return 1
    echo "$metadata"
}

extract_json_field() {
    local json="$1"
    local field="$2"
    local default="$3"
    local value

    value=$(jq -r ".$field // \"$default\"" <<< "$json" 2>>"$LOG_FILE") || {
        log_error "Failed to parse JSON field: $field"
        echo "$default"
        return 1
    }

    echo "$value"
}

track_exists() {
    local track_id="$1"
    local count

    count=$(sqlite3 "$DB" "SELECT COUNT(*) FROM tracks WHERE id = '$(sqlite_escape "$track_id")';")
    [[ "$count" -gt 0 ]]
}

insert_track() {
    local track_id="$1"
    local playlist_id="$2"
    local track_number="$3"
    local title="$4"
    local artist="$5"
    local album="$6"
    local thumbnail_url="$7"

    if ! sqlite3 "$DB" <<EOF_SQL
INSERT OR REPLACE INTO tracks (
    id,
    playlist_id,
    track_number,
    title,
    artist,
    album,
    thumbnail_url
) VALUES (
    '$(sqlite_escape "$track_id")',
    '$(sqlite_escape "$playlist_id")',
    $track_number,
    '$(sqlite_escape "$title")',
    '$(sqlite_escape "$artist")',
    '$(sqlite_escape "$album")',
    '$(sqlite_escape "$thumbnail_url")'
);
EOF_SQL
    then
        log_error "Failed to insert track: $track_id"
        return 1
    fi
}

get_playlist_track_count() {
    local playlist_id="$1"
    sqlite3 "$DB" "SELECT COUNT(*) FROM tracks WHERE playlist_id = '$(sqlite_escape "$playlist_id")';"
}

process_track() {
    local track_id="$1"
    local playlist_id="$2"
    local track_number="$3"
    local index_display="$4"
    local total_tracks="$5"

    if track_exists "$track_id"; then
        local existing_title
        existing_title=$(sqlite3 "$DB" "SELECT title FROM tracks WHERE id = '$(sqlite_escape "$track_id")';")
#        echo -e "${RED}[$index_display/$total_tracks] Exists:${RESET} $existing_title"
#        return 0
    fi

    local metadata title artist album thumbnail_url
    metadata=$(fetch_track_metadata "$track_id" "$playlist_id" "$track_number") || return 1
    title=$(sanitize_db_entry "$(extract_json_field "$metadata" "title" "$DEFAULT_TRACK_TITLE")")
    artist=$(sanitize_db_entry "$(extract_json_field "$metadata" "artist" "$DEFAULT_ARTIST")")
    album=$(sanitize_db_entry "$(extract_json_field "$metadata" "album" "$DEFAULT_ALBUM")")
    thumbnail_url=$(extract_json_field "$metadata" "thumbnail" "")

    echo -e "${GREEN}[$index_display/$total_tracks] ${RESET}$title"

    insert_track "$track_id" "$playlist_id" "$track_number" "$title" "$artist" "$album" "$thumbnail_url" || {
        log_error "Failed to insert track: $track_id"
        return 1
    }

    return 0
}

process_playlist() {
    local input="$1"
    local url playlist_id playlist_metadata playlist_title
    local -a track_ids
    local total_tracks new_count

    playlist_id=$(extract_playlist_id "$input") || return 1
    url="https://music.youtube.com/playlist?list=$playlist_id"

    playlist_metadata=$(fetch_playlist_metadata "$url" "$playlist_id") || return 1
    playlist_title=$(extract_json_field "$playlist_metadata" "title" "$DEFAULT_PLAYLIST_TITLE")

    log_info "$YELLOW" "$playlist_title"

    mapfile -t track_ids < <(jq -r '.entries[].id' <<< "$playlist_metadata" 2>>"$LOG_FILE")
    total_tracks=${#track_ids[@]}

    if [[ $total_tracks -eq 0 ]]; then
        log_error "No tracks found in playlist: $playlist_title"
        return 1
    fi

    log_info "$YELLOW" "Processing $total_tracks tracks"
    echo ""

    for i in "${!track_ids[@]}"; do
        local track_number=$((i + 1))
        local index_display
        local track_id="${track_ids[i]}"

        printf -v index_display "$TRACK_NUMBER_FORMAT" "$track_number"

        process_track "$track_id" "$playlist_id" "$track_number" "$index_display" "$total_tracks" || {
            log_error "Failed to process track $track_number: $track_id"
            continue
        }
    done

    new_count=$(get_playlist_track_count "$playlist_id")
    log_debug "Playlist $playlist_id now has $new_count tracks in database"

    return 0
}

process_url() {
    local url="$1"

    if is_playlist_url "$url"; then
        process_playlist "$url"
    else
        local track_id
        track_id=$(echo "$url" | grep -oP '(?<=v=)[^&]+') || {
            log_error "Invalid track URL: $url"
            return 1
        }

        if [[ -z "$track_id" ]]; then
            log_error "Could not extract track ID from URL: $url"
            return 1
        fi

        echo ""

        local dummy_playlist_id="single_track_$track_id"
        process_track "$track_id" "$dummy_playlist_id" 1 1 1
    fi
}

process_url_file() {
    local url_file="$1"

    [[ -f "$url_file" ]] || {
        log_error "Playlist file not found: $url_file"
        return "$EXIT_FILE_NOT_FOUND"
    }

    local total=0
    local processed=0
    local failed=0
    local line
    local tmp_file

    tmp_file="$(mktemp)" || {
        log_error "Failed to create temporary file"
        return 1
    }

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -n "${line//[[:space:]]/}" ]] || continue
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        total=$((total + 1))
    done < "$url_file"

    if [[ "$total" -eq 0 ]]; then
        rm -f "$tmp_file"
        log_error "No playlist URLs found in $url_file"
        return 1
    fi

    while IFS= read -r line || [[ -n "$line" ]]; do
        local url
        url="$(echo "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"

        if [[ -z "$url" || "$url" =~ ^# ]]; then
            printf '%s\n' "$line" >> "$tmp_file"
            continue
        fi

        processed=$((processed + 1))
        echo -e "${CYAN}=== [$processed/$total] Processing source ===${RESET}"

        if process_url "$url"; then
            echo -e "${GREEN}Processed and removed from plist.txt:${RESET} $url"
        else
            failed=$((failed + 1))
            log_error "Failed to process: $url"
            printf '%s\n' "$line" >> "$tmp_file"
        fi

        echo ""
    done < "$url_file"

    if ! mv "$tmp_file" "$url_file"; then
        rm -f "$tmp_file"
        log_error "Failed to update playlist file: $url_file"
        return 1
    fi

    if [[ "$failed" -gt 0 ]]; then
        log_error "$failed source(s) failed during metadata fetch"
        return 1
    fi

    return 0
}

get_metadata_main() {
    local url=""
    local url_file="$PLAYLIST_FILE"

    ensure_environment || return $?
    validate_metadata_dependencies || return $?
    init_raw_metadata_db || return $?

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -f|--file)
                [[ $# -ge 2 ]] || {
                    log_error "Missing argument for $1"
                    return "$EXIT_INVALID_ARGS"
                }
                url_file="$2"
                shift 2
                ;;
            -u|--url)
                [[ $# -ge 2 ]] || {
                    log_error "Missing argument for $1"
                    return "$EXIT_INVALID_ARGS"
                }
                url="$2"
                shift 2
                ;;
            -F|--force)
                FORCE_REFRESH=1
                shift
                ;;
            -h|--help)
                cat <<EOF_HELP
Usage: get-metadata.sh [options]

Options:
  -f, --file FILE   Read playlist/track URLs from FILE
  -u, --url URL     Process a single playlist or track URL
  -F, --force       Re-download playlist/track JSON and overwrite raw cache
  -h, --help        Show this help
EOF_HELP
                return 0
                ;;
            *)
                log_error "Unknown option: $1"
                return "$EXIT_INVALID_ARGS"
                ;;
        esac
    done

    if [[ -n "$url" ]]; then
        process_url "$url"
    else
        process_url_file "$url_file"
    fi

    return "$EXIT_SUCCESS"
}
