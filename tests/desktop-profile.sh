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
source "$REPO_ROOT/lib/dotfiles.sh"

pacman() {
    printf 'pacman %s\n' "$*" >> "$TEST_LOG"
    if [[ "$1" == "-Si" && "$2" == "dux-shell" ]]; then
        return 0
    fi
    if [[ "$1" == "-S" && "$*" == *"dux-shell"* ]]; then
        return 0
    fi
    return 1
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
install_dms_packages "$REPO_ROOT"

grep -Fq 'pacman -Si dux-shell' "$TEST_LOG"
grep -Fq 'pacman -S --needed --noconfirm dux-shell' "$TEST_LOG"
grep -Fq 'aur -S --needed --noconfirm dux-greeter-git' "$TEST_LOG"
grep -Fxq 'greetd' "$REPO_ROOT/packages/login.txt"
if tr -d '\r' < "$REPO_ROOT/packages/login.txt" | grep -Eq '^(greetd-regreet|cage)$'; then
    printf 'The fixed profile must use DMS Greeter instead of Regreet and Cage.\n' >&2
    exit 1
fi
grep -Fq 'shell /usr/bin/zsh' "$REPO_ROOT/configs/shared/kitty/kitty.conf"
if grep -Fq 'fish' "$REPO_ROOT/configs/shared/kitty/kitty.conf"; then
    printf 'Kitty must not reference the removed Fish shell.\n' >&2
    exit 1
fi
for settings_file in \
    "$REPO_ROOT/configs/shared/DankMaterialShell/settings.json" \
    "$REPO_ROOT/configs/niri/DankMaterialShell/settings.json" \
    "$REPO_ROOT/configs/hyprland/DankMaterialShell/settings.json"; do
    grep -Fq '"clockFormat": "24h"' "$settings_file"
    if ! jq -e '.desktopClockEnabled == false and .systemMonitorEnabled == false and
        (.desktopWidgetInstances | length == 0)' "$settings_file" >/dev/null; then
        printf 'The fixed DMS profile must leave the desktop center empty.\n' >&2
        exit 1
    fi
    if ! jq -e '.lockScreenShowTime == false and
        ([.lockScreenWidgetInstances[]? | select(.id == "lock_clock" and .enabled == true)] | length == 0)' \
        "$settings_file" >/dev/null; then
        printf 'The fixed DMS profile must not show a centered lock-screen clock.\n' >&2
        exit 1
    fi
done
if grep -Fq 'date +"%H:%M:%S"' "$REPO_ROOT/configs/hyprland/hypr/hyprlock.conf"; then
    printf 'Hyprlock must not draw a centered time label over the wallpaper.\n' >&2
    exit 1
fi

tr -d '\r' < "$REPO_ROOT/packages/apps-required.txt" | grep -Fxq 'zen-browser-bin'
if tr -d '\r' < "$REPO_ROOT/packages/niri.txt" | grep -Eq '^(mako|waybar|swayidle|sway-audio-idle-inhibit-git)$'; then
    printf 'The fixed DMS profile contains a conflicting or unused Niri service.\n' >&2
    exit 1
fi
install_required_apps "$REPO_ROOT"
grep -Fq 'aur -S --needed --noconfirm zen-browser-bin' "$TEST_LOG"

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
grep -Fq 'arch-dots-start-niri-desktop' "$REPO_ROOT/configs/niri/niri/dms/startup.kdl"
grep -Fq 'local dms_dir="$config_dir/dms"' "$REPO_ROOT/lib/dotfiles.sh"
grep -Fq 'local dms_settings="$user_home/.config/dms/settings.json"' "$REPO_ROOT/install.sh"
grep -Fq 'local dms_theme="$user_home/.config/dms/themes/catppuccin/theme.json"' "$REPO_ROOT/install.sh"
if grep -Eq 'spawn-at-startup.*dms.*run|arch-dots-run-dms' \
    "$REPO_ROOT/configs/niri/niri/dms/startup.kdl" "$REPO_ROOT/lib/dotfiles.sh"; then
    printf 'DMS must be started by its graphical-session systemd unit, not Niri autostart.\n' >&2
    exit 1
fi
legacy_dms_dir="$TEST_ROOT/dms-config/DankMaterialShell"
mkdir -p "$legacy_dms_dir"
printf 'preserve old DMS config\n' > "$legacy_dms_dir/settings.json"
archive_legacy_dms_config "$TEST_ROOT/dms-config"
[[ ! -e "$legacy_dms_dir" ]]
legacy_backup="$(find "$TEST_ROOT/dms-config" -maxdepth 1 -type d -name 'DankMaterialShell.backup-*' -print -quit)"
[[ -n "$legacy_backup" && -f "$legacy_backup/settings.json" ]]
grep -Fq 'Mod+L hotkey-overlay-title="Application Launcher"' "$REPO_ROOT/configs/niri/niri/dms/binds.kdl"
if grep -Fq 'Mod+L     { focus-column-right;' "$REPO_ROOT/configs/niri/niri/binds.kdl"; then
    printf 'Super+L must launch the app search rather than move focus right.\n' >&2
    exit 1
fi
grep -Fq 'Mod+R { switch-preset-column-width; }' "$REPO_ROOT/configs/niri/niri/binds.kdl"
grep -A4 -F '"id": "lock_power"' "$REPO_ROOT/configs/shared/DankMaterialShell/settings.json" |
    grep -Fq '"enabled": true'
if ! grep -Fq 'pkill -x waybar' "$REPO_ROOT/scripts/start-niri-desktop.sh" ||
    ! grep -Fq 'pkill -x noctalia-shell' "$REPO_ROOT/scripts/start-niri-desktop.sh" ||
    ! grep -Fq 'dms ipc call wallpaper set' "$REPO_ROOT/scripts/start-niri-desktop.sh"; then
    printf 'The DMS startup script does not clean up legacy bars or apply the wallpaper.\n' >&2
    exit 1
fi

get_user_home() {
    printf '%s\n' "$TEST_ROOT/home"
}

mkdir -p "$TEST_ROOT/home/.config/donarch"
ln -s "$REPO_ROOT/assets" "$TEST_ROOT/home/.config/donarch/assets"
jq() {
    printf '{\n  "wallpaperPath": "%s"\n}\n' "$4"
}
setup_wallpapers "$REPO_ROOT" false true
[[ -f "$TEST_ROOT/home/.config/donarch/assets/wallpapers/main-wallpaper.jpg" ]]
[[ ! -e "$REPO_ROOT/configs/niri/niri/wallpapers" ]]
grep -Fq '"wallpaperPath": "' "$TEST_ROOT/home/.local/state/dms/session.json"
printf '{"wallpaperPath":"custom-wallpaper"}\n' > "$TEST_ROOT/home/.local/state/dms/session.json"
setup_wallpapers "$REPO_ROOT" false true
grep -Fq '"wallpaperPath":"custom-wallpaper"' "$TEST_ROOT/home/.local/state/dms/session.json"
if ! tr -d '\r' < "$REPO_ROOT/configs/niri/DankMaterialShell/settings.json" |
    grep -Eq '"showDock"[[:space:]]*:[[:space:]]*false'; then
    printf 'The DMS dock should be hidden in the default profile.\n' >&2
    exit 1
fi

mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/home/.local/share/donarch"
ln -s "$REPO_ROOT/assets/wallpapers/main-wallpaper.jpg" \
    "$TEST_ROOT/home/.local/share/donarch/current-wallpaper"
cat > "$TEST_ROOT/bin/dms" <<'EOF'
#!/usr/bin/env bash
printf 'dms %s\n' "$*" >> "$TEST_LOG"
[[ "$*" == "ipc call wallpaper set "* ]]
EOF
cat > "$TEST_ROOT/bin/dms-greeter" <<'EOF'
#!/usr/bin/env bash
printf 'dms-greeter %s\n' "$*" >> "$TEST_LOG"
[[ "$*" == "sync --profile --yes" ]]
EOF
cat > "$TEST_ROOT/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat > "$TEST_ROOT/bin/pkill" <<'EOF'
#!/usr/bin/env bash
printf 'pkill %s\n' "$*" >> "$TEST_LOG"
EOF
cat > "$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat > "$TEST_ROOT/bin/swaybg" <<'EOF'
#!/usr/bin/env bash
printf 'swaybg %s\n' "$*" >> "$TEST_LOG"
exec /usr/bin/sleep 30
EOF
cat > "$TEST_ROOT/bin/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TEST_ROOT/bin/"*
PATH="$TEST_ROOT/bin:$PATH" HOME="$TEST_ROOT/home" \
    bash "$REPO_ROOT/scripts/start-niri-desktop.sh"
grep -Fq 'dms ipc call wallpaper set' "$TEST_LOG"
grep -Fq 'dms-greeter sync --profile --yes' "$TEST_LOG"
grep -Fq 'pkill -x waybar' "$TEST_LOG"
grep -Fq 'swaybg -i ' "$TEST_LOG"
if (( $(grep -nF 'swaybg -i ' "$TEST_LOG" | head -n 1 | cut -d: -f1) >=
    $(grep -nF 'dms ipc call wallpaper set' "$TEST_LOG" | head -n 1 | cut -d: -f1) )); then
    printf 'The wallpaper fallback must start before DMS wallpaper initialization.\n' >&2
    exit 1
fi

mkdir -p "$TEST_ROOT/home-without-wallpaper"
: > "$TEST_LOG"
PATH="$TEST_ROOT/bin:$PATH" HOME="$TEST_ROOT/home-without-wallpaper" \
    bash "$REPO_ROOT/scripts/start-niri-desktop.sh" 2> "$TEST_ROOT/no-wallpaper.log"
if grep -Fq 'dms ipc call wallpaper set' "$TEST_LOG"; then
    printf 'DMS wallpaper IPC must not be called with a missing wallpaper.\n' >&2
    exit 1
fi
grep -Fq 'DMS will keep the desktop shell active' "$TEST_ROOT/no-wallpaper.log"
if grep -Fq 'dms run' "$TEST_LOG"; then
    printf 'DMS startup must remain owned by the graphical-session service.\n' >&2
    exit 1
fi

printf 'Fixed Niri/DMS profile and wallpaper tests passed.\n'
