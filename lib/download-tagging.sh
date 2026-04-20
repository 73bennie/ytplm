#!/usr/bin/env bash
# DESC: Download file and tagging helpers for ytplm
# TAGS: bash, ffmpeg, yt-dlp, download, tagging, ytplm

: <<'DOC'
Download file/tagging helpers for ytplm.

Responsibilities:
- ensure target download directories exist
- tag downloaded or existing opus files
- download album art
- reconcile DB state with existing canonical files
- download track audio files
DOC

ensure_download_dirs() {
    local artist="$1"
    local album="$2"
    local safe_artist="$3"
    local safe_album="$4"

    mkdir -p "$DOWNLOAD_DIR" || {
        log_error "Failed to create download root: $DOWNLOAD_DIR"
        return 1
    }

    mkdir -p "$DOWNLOAD_DIR/$safe_artist/$safe_album" || {
        log_error "Failed to create album directory for: $artist - $album"
        return 1
    }

    return 0
}

tag_opus_file() {
    local infile="$1"
    local title="$2"
    local artist="$3"
    local album="$4"
    local genre="$5"
    local track_id="$6"
    local playlist_id="$7"
    local tmpfile
    local basename_only
    local track_number
    local -a ffmpeg_cmd

    tmpfile="$(mktemp --suffix=".opus")"
    basename_only="$(basename "$infile" .opus)"
    track_number="${basename_only%% -*}"

    ffmpeg_cmd=(
        ffmpeg -nostdin -loglevel error -y
        -i "$infile"
        -c copy
        -metadata "artist=$artist"
        -metadata "album=$album"
        -metadata "title=$title"
        -metadata "track=$track_number"
        -metadata "track_id=$track_id"
        -metadata "playlist_id=$playlist_id"
    )

    if [[ -n "$genre" ]]; then
        ffmpeg_cmd+=(-metadata "genre=$genre")
    fi

    ffmpeg_cmd+=("$tmpfile")

    if "${ffmpeg_cmd[@]}"; then
        if [[ -s "$tmpfile" ]]; then
            mv "$tmpfile" "$infile"
            mark_track_tagged "$track_id"
            return 0
        fi
    fi

    rm -f "$tmpfile"
    return 1
}

ensure_album_art() {
    local playlist_id="$1"
    local cover_dir="$2"
    local thumb_url
    local track_id

    if [[ -f "$cover_dir/folder.jpg" ]]; then
        echo "✓ Album art already exists"
        return 0
    fi

    thumb_url="$(get_playlist_thumbnail "$playlist_id")"
    if [[ -z "$thumb_url" ]]; then
        echo "  ✗ No thumbnail URL available"
        return 0
    fi

    track_id="$(get_playlist_first_track "$playlist_id")"
    if [[ -z "$track_id" ]]; then
        echo "  ✗ No track ID found for album art download"
        return 0
    fi

    echo "⬇ Downloading album art..."

    if yt-dlp --cookies-from-browser chrome --write-thumbnail --skip-download --convert-thumbnails jpg \
        --output "$cover_dir/cover" \
        "https://www.youtube.com/watch?v=$track_id" >>"$LOG_FILE" 2>&1; then
        if [[ -f "$cover_dir/cover.jpg" ]]; then
            mv "$cover_dir/cover.jpg" "$cover_dir/folder.jpg"
            echo "  ✓ Downloaded album art"
            return 0
        fi
    fi

    echo "  ✗ Failed to download album art"
    rm -f "$cover_dir/cover.jpg"
    return 0
}

reconcile_existing_file() {
    local filename="$1"
    local track_id="$2"
    local title="$3"
    local artist="$4"
    local album="$5"
    local genre="$6"
    local playlist_id="$7"

    if [[ ! -f "$filename" ]]; then
        return 1
    fi

    mark_track_downloaded "$track_id"

    if ! tag_opus_file "$filename" "$title" "$artist" "$album" "$genre" "$track_id" "$playlist_id"; then
        log_error "Failed to retag existing file: $filename"
        return 1
    fi

    return 0
}

download_track_file() {
    local track_id="$1"
    local filename="$2"

    if yt-dlp --cookies-from-browser chrome -f bestaudio --extract-audio --audio-format opus \
        --output "$filename" \
        --force-overwrites \
        "https://music.youtube.com/watch?v=$track_id" \
        --no-warnings >>"$LOG_FILE" 2>&1; then
        return 0
    fi

    return 1
}
