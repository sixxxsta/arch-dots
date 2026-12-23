#!/usr/bin/env bash
set -u

if [[ "${EUID}" -eq 0 ]]; then
    printf 'Do not start the Niri desktop shell as root.\n' >&2
    exit 1
fi

wallpaper="${HOME}/.local/share/donarch/current-wallpaper"
if [[ ! -r "$wallpaper" ]]; then
    wallpaper="${HOME}/.config/donarch/assets/wallpapers/main-wallpaper.jpg"
fi
if [[ ! -r "$wallpaper" ]]; then
    printf 'Arch Dots wallpaper is missing: %s; starting DMS without changing the wallpaper.\n' "$wallpaper" >&2
    wallpaper=""
fi

# DMS provides the bar and notifications; stop leftovers from older sessions.
for unit in waybar.service mako.service noctalia.service noctalia-shell.service; do
    if systemctl --user is-enabled "$unit" >/dev/null 2>&1; then
        if ! systemctl --user disable --now "$unit" >/dev/null 2>&1; then
            printf 'Could not disable the conflicting user service: %s\n' "$unit" >&2
        fi
    fi
done

pkill -x waybar >/dev/null 2>&1 || true
pkill -x mako >/dev/null 2>&1 || true
pkill -x noctalia-shell >/dev/null 2>&1 || true
pkill -x swaybg >/dev/null 2>&1 || true

if [[ -z "$wallpaper" ]]; then
    printf 'No wallpaper is available; DMS was started independently and will keep the desktop shell active.\n' >&2
    exit 0
fi

swaybg_pid=""
if command -v swaybg >/dev/null 2>&1; then
    swaybg -i "$wallpaper" -m fill >/dev/null 2>&1 &
    swaybg_pid=$!
    sleep 0.2
    if ! kill -0 "$swaybg_pid" >/dev/null 2>&1; then
        printf 'swaybg could not start the early wallpaper fallback.\n' >&2
        swaybg_pid=""
    fi
fi

if ! command -v dms >/dev/null 2>&1; then
    printf 'DMS is not installed or is not available in PATH; keeping the swaybg wallpaper fallback.\n' >&2
    [[ -n "$swaybg_pid" ]] || exit 1
    exit 0
fi

sync_greeter_profile() {
    if ! command -v dms-greeter >/dev/null 2>&1; then
        printf 'DMS Greeter is unavailable; the login wallpaper will not be synchronized.\n' >&2
        return 0
    fi

    local sync_output
    if ! sync_output="$(dms-greeter sync --profile --yes 2>&1)"; then
        printf 'Could not synchronize the DMS Greeter wallpaper profile:\n%s\n' "$sync_output" >&2
    fi
}

for attempt in {1..30}; do
    if dms ipc call wallpaper set "$wallpaper" >/dev/null 2>&1; then
        sleep 1
        if [[ -n "$swaybg_pid" ]] && kill -0 "$swaybg_pid" >/dev/null 2>&1; then
            kill "$swaybg_pid" >/dev/null 2>&1 || {
                printf 'Could not stop the temporary swaybg wallpaper fallback.\n' >&2
                exit 1
            }
        fi
        pkill -x waybar >/dev/null 2>&1 || true
        pkill -x mako >/dev/null 2>&1 || true
        pkill -x noctalia-shell >/dev/null 2>&1 || true
        sync_greeter_profile
        exit 0
    fi
    sleep 0.5
done

printf 'DMS did not accept the wallpaper command; using swaybg as a fallback.\n' >&2
if [[ -n "$swaybg_pid" ]] && kill -0 "$swaybg_pid" >/dev/null 2>&1; then
    printf 'Keeping the early swaybg wallpaper fallback active.\n' >&2
    exit 0
fi
if ! command -v swaybg >/dev/null 2>&1; then
    printf 'swaybg is not installed; wallpaper could not be applied.\n' >&2
    exit 1
fi

swaybg -i "$wallpaper" -m fill >/dev/null 2>&1 &
sleep 0.2
if ! kill -0 "$!" >/dev/null 2>&1; then
    printf 'swaybg failed to apply the wallpaper.\n' >&2
    exit 1
fi
