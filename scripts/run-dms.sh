#!/usr/bin/env bash
set -u

if [[ "${EUID}" -eq 0 ]]; then
    printf 'Do not start DMS as root.\n' >&2
    exit 1
fi

if ! command -v dms >/dev/null 2>&1; then
    printf 'DMS is not installed or is not available in PATH.\n' >&2
    exit 1
fi

log_dir="${XDG_STATE_HOME:-$HOME/.local/state}/donarch"
if ! mkdir -p "$log_dir"; then
    printf 'Could not create DMS log directory: %s\n' "$log_dir" >&2
    exit 1
fi

exec dms run >> "$log_dir/dms-startup.log" 2>&1
