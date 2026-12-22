#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/arch-dots-desktop.XXXXXX")"
trap 'rm -rf -- "$TEST_ROOT"' EXIT

export TEST_LOG="$TEST_ROOT/commands.log"
: > "$TEST_LOG"

mkdir -p "$TEST_ROOT/lib"
for library in utils.sh packages.sh themes.sh; do
    tr -d '\r' < "$REPO_ROOT/lib/$library" > "$TEST_ROOT/lib/$library"
done
source "$TEST_ROOT/lib/packages.sh"
source "$TEST_ROOT/lib/themes.sh"

pacman() {
    printf 'pacman %s\n' "$*" >> "$TEST_LOG"
    if [[ "$1" == "-Q" && ( "$2" == "noctalia-shell" || "$2" == "noctalia-qs" ) ]]; then
        return 0
    fi
    return 0
}

sudo() {
    [[ "$1" == "pacman" ]] || return 1
    shift
    pacman "$@"
}

test_aur_helper() {
    printf 'aur %s\n' "$*" >> "$TEST_LOG"
}

AUR_HELPER=test_aur_helper
install_dms_packages

grep -Fq 'pacman -R --noconfirm noctalia-shell' "$TEST_LOG"
grep -Fq 'pacman -R --noconfirm noctalia-qs' "$TEST_LOG"
grep -Fq 'pacman -S --needed --noconfirm quickshell' "$TEST_LOG"
grep -Fq 'aur -S --needed --noconfirm dms-shell-git' "$TEST_LOG"
if grep -Fq ' -Rns ' "$TEST_LOG"; then
    printf 'DMS setup must not remove shared dependencies.\n' >&2
    exit 1
fi

tr -d '\r' < "$REPO_ROOT/packages/apps-required.txt" | grep -Fxq 'zen-browser-bin'
if tr -d '\r' < "$REPO_ROOT/packages/niri.txt" | grep -Eq '^(mako|waybar|swayidle|sway-audio-idle-inhibit-git)$'; then
    printf 'The fixed DMS profile contains a conflicting or unused Niri service.\n' >&2
    exit 1
fi

if grep -Eq 'select_(compositors|shell|optional_apps|dcli)|prompt_dcli_installation|install_optional_apps' "$REPO_ROOT/install.sh"; then
    printf 'The installer still contains interactive profile selection.\n' >&2
    exit 1
fi
if grep -Fq 'check_base_packages' "$REPO_ROOT/lib/checks.sh"; then
    printf 'System checks must not install packages before the full system upgrade.\n' >&2
    exit 1
fi

update_line="$(grep -nF 'update_system || die' "$REPO_ROOT/install.sh" | cut -d: -f1)"
core_line="$(grep -nF 'install_core_packages "$REPO_DIR" || die' "$REPO_ROOT/install.sh" | cut -d: -f1)"
hardware_line="$(grep -nF 'detect_hardware "$REPO_DIR" || die' "$REPO_ROOT/install.sh" | tail -n 1 | cut -d: -f1)"
if [[ -z "$update_line" || -z "$core_line" || -z "$hardware_line" ]] ||
    (( update_line >= core_line || core_line >= hardware_line )); then
    printf 'The full upgrade, core packages, and hardware detection are out of order.\n' >&2
    exit 1
fi

grep -Fq 'include "dms/binds.kdl"' "$REPO_ROOT/configs/niri/niri/config.kdl"
grep -Fq 'include "dms/startup.kdl"' "$REPO_ROOT/configs/niri/niri/config.kdl"
grep -Fq 'spawn-at-startup "dms" "run"' "$REPO_ROOT/configs/niri/niri/dms/startup.kdl"
if grep -Eq 'spawn-at-startup "(sunshine|swayidle|mako|waybar)"' "$REPO_ROOT/configs/niri/niri/startup.kdl"; then
    printf 'Niri starts a service outside the fixed DMS profile.\n' >&2
    exit 1
fi

get_user_home() {
    printf '%s\n' "$TEST_ROOT/home"
}

mkdir -p "$TEST_ROOT/home/.config/donarch"
ln -s "$REPO_ROOT/assets" "$TEST_ROOT/home/.config/donarch/assets"
setup_wallpapers "$REPO_ROOT" false true
[[ -f "$TEST_ROOT/home/.config/donarch/assets/wallpapers/main-wallpaper.jpg" ]]
[[ ! -e "$REPO_ROOT/configs/niri/niri/wallpapers" ]]

printf 'Fixed Niri/DMS profile and wallpaper tests passed.\n'
