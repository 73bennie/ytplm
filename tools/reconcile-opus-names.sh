#!/usr/bin/env bash
# DESC: Rename legacy opus files to current sanitized filenames
# TAGS: bash, opus, rename, sanitize, ytplm

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

source "$PROJECT_ROOT/lib/config.sh"
source "$PROJECT_ROOT/lib/common.sh"

usage() {
    cat <<'EOF'
Usage: reconcile-opus-names.sh [OPTIONS] [DIR]

Rename .opus files using ytplm's current sanitize_filename() helper.

Arguments:
  DIR             Root directory to scan (default: $HOME/Music)

Options:
  -n, --dry-run   Show proposed renames only (default)
  -y, --apply     Perform the renames
  -h, --help      Show this help

Notes:
- Only renames filenames, not directories.
- Skips files whose sanitized name is unchanged.
- Skips when destination already exists.
EOF
}

main() {
    local mode="dry-run"
    local root="${HOME}/Music"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -n|--dry-run)
                mode="dry-run"
                shift
                ;;
            -y|--apply)
                mode="apply"
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            -*)
                echo "Unknown option: $1" >&2
                usage >&2
                exit 1
                ;;
            *)
                root="$1"
                shift
                ;;
        esac
    done

    [[ -d "$root" ]] || {
        echo "Directory not found: $root" >&2
        exit 1
    }

    local changed=0
    local skipped_same=0
    local skipped_exists=0
    local failed=0
    local scanned=0

    while IFS= read -r -d '' file; do
        local dir base stem new_stem new_base target

        ((scanned+=1))

        dir="${file%/*}"
        base="${file##*/}"
        stem="${base%.opus}"
        new_stem="$(sanitize_filename "$stem")"
        new_base="${new_stem}.opus"
        target="$dir/$new_base"

        if [[ "$base" == "$new_base" ]]; then
            ((skipped_same+=1))
            continue
        fi

        if [[ -e "$target" ]]; then
            printf '[SKIP exists] %s -> %s\n' "$base" "$new_base"
            ((skipped_exists+=1))
            continue
        fi

        if [[ "$mode" == "dry-run" ]]; then
            printf '[RENAME] %s -> %s\n' "$base" "$new_base"
            ((changed+=1))
            continue
        fi

        if mv -n -- "$file" "$target"; then
            printf '[OK] %s -> %s\n' "$base" "$new_base"
            ((changed+=1))
        else
            printf '[FAIL] %s\n' "$base" >&2
            ((failed+=1))
        fi
    done < <(find "$root" -type f -iname '*.opus' -print0)

    echo
    echo "Mode:           $mode"
    echo "Scanned:        $scanned"
    echo "Renamed/shown:  $changed"
    echo "Skipped same:   $skipped_same"
    echo "Skipped exists: $skipped_exists"
    echo "Failed:         $failed"
}

main "$@"
