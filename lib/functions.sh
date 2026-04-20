#!/usr/bin/env bash
# DESC: Compatibility shim for shared ytplm helpers
# TAGS: bash, helpers, compatibility, ytplm

: <<'DOC'
Compatibility wrapper for older code that still sources functions.sh.

Source of truth:
- shared helpers now live in lib/common.sh

This file should stay minimal and should not grow new logic.
DOC

_FUNCTIONS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${_FUNCTIONS_DIR}/common.sh"
