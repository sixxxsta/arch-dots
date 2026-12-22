#!/usr/bin/env bash
# Notify about available Arch and AUR updates without installing them.

set -euo pipefail

if ! command -v checkupdates >/dev/null 2>&1; then
    printf 'checkupdates is unavailable; install pacman-contrib first.\n' >&2
    exit 1
fi

if ! command -v notify-send >/dev/null 2>&1; then
    printf 'notify-send is unavailable; install libnotify first.\n' >&2
    exit 1
fi

if ! official_updates="$(checkupdates 2>&1)"; then
    printf 'Could not check official package updates: %s\n' "$official_updates" >&2
    exit 1
fi

aur_updates=""
if command -v paru >/dev/null 2>&1; then
    if ! aur_updates="$(paru -Qua 2>&1)"; then
        printf 'Could not check AUR updates: %s\n' "$aur_updates" >&2
        exit 1
    fi
elif command -v yay >/dev/null 2>&1; then
    if ! aur_updates="$(yay -Qua 2>&1)"; then
        printf 'Could not check AUR updates: %s\n' "$aur_updates" >&2
        exit 1
    fi
fi

updates="$(printf '%s\n%s\n' "$official_updates" "$aur_updates" | sed '/^[[:space:]]*$/d')"
if [ -z "$updates" ]; then
    exit 0
fi

update_count="$(printf '%s\n' "$updates" | wc -l)"
details="$(printf '%s\n' "$updates" | sed -n '1,10p')"
if [ "$update_count" -gt 10 ]; then
    details="$details
...and $((update_count - 10)) more"
fi

notify-send \
    --app-name="Arch Dots" \
    "Updates available ($update_count)" \
    "$details

Run 'update' in a terminal to review and install them."
