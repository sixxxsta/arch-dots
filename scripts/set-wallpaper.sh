#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WALLPAPER_DIR="$REPO_DIR/assets/wallpapers"

usage() {
    printf 'Usage: %s [image-file]\n' "${0##*/}"
    printf 'Choose a bundled wallpaper, or set a custom image file.\n'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

if (( $# > 1 )); then
    usage >&2
    exit 2
fi

if (( $# == 1 )); then
    if ! selected_wallpaper="$(realpath -e -- "$1")" || [[ ! -f "$selected_wallpaper" ]]; then
        printf 'Wallpaper file not found: %s\n' "$1" >&2
        exit 1
    fi
else
    if ! command -v dialog >/dev/null 2>&1; then
        printf 'The wallpaper menu requires dialog. Install it or pass an image path.\n' >&2
        exit 1
    fi

    mapfile -d '' -t wallpapers < <(
        {
            find "$WALLPAPER_DIR" -maxdepth 1 -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) -print0
        } | sort -z
    )

    if (( ${#wallpapers[@]} == 0 )); then
        printf 'No wallpapers found in %s.\n' "$WALLPAPER_DIR" >&2
        exit 1
    fi

    menu_items=()
    for index in "${!wallpapers[@]}"; do
        menu_items+=("$((index + 1))" "$(basename -- "${wallpapers[$index]}")")
    done

    if ! choice="$(dialog --stdout --clear --title 'Arch Dots wallpapers' \
        --menu 'Choose a wallpaper (Esc to cancel)' 20 78 12 "${menu_items[@]}")"; then
        printf 'Wallpaper selection cancelled.\n'
        exit 0
    fi
    selected_wallpaper="${wallpapers[$((choice - 1))]}"
fi

state_dir="$HOME/.local/share/donarch"
current_wallpaper="$state_dir/current-wallpaper"
mkdir -p -- "$state_dir"

if [[ -e "$current_wallpaper" && ! -L "$current_wallpaper" ]]; then
    backup="$current_wallpaper.backup-$(date +%Y%m%d-%H%M%S)"
    mv -- "$current_wallpaper" "$backup"
    printf 'Moved existing wallpaper file to %s\n' "$backup"
fi

ln -sfn -- "$selected_wallpaper" "$current_wallpaper"
printf 'Saved wallpaper: %s\n' "$selected_wallpaper"

if command -v dms >/dev/null 2>&1 && dms ipc call wallpaper set "$current_wallpaper" >/dev/null 2>&1; then
    printf 'Applied wallpaper through DMS.\n'
elif command -v swaybg >/dev/null 2>&1; then
    printf 'DMS is not available in this session; applying wallpaper through swaybg.\n' >&2
    if pgrep -x swaybg >/dev/null 2>&1; then
        pkill -x swaybg
    fi

    swaybg -i "$current_wallpaper" -m fill >/dev/null 2>&1 &
    swaybg_pid=$!
    sleep 0.1
    if ! kill -0 "$swaybg_pid" >/dev/null 2>&1; then
        printf 'Wallpaper saved, but swaybg could not apply it in this session.\n' >&2
        exit 1
    fi
else
    printf 'swaybg is unavailable; the wallpaper will be used at the next Niri session.\n'
fi
