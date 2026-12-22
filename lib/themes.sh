#!/usr/bin/env bash
# Theme application functions for donarch installer
# Adapted from install-hyprland-dotfiles.sh and install-niri-dotfiles.sh

# Source utils for logging
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/utils.sh"

backup_theme_target() {
    local target="$1"
    local backup

    if [ ! -e "$target" ] && [ ! -L "$target" ]; then
        return 0
    fi

    backup="$target.backup-$(date +%Y%m%d_%H%M%S)"
    if [ -e "$backup" ] || [ -L "$backup" ]; then
        log_error "Theme configuration backup already exists: $backup"
        return 1
    fi

    if ! mv -- "$target" "$backup"; then
        log_error "Could not back up theme configuration: $target"
        return 1
    fi

    log_warn "Existing theme configuration backed up to: $backup"
}

# Apply gsettings (handles both sudo and non-sudo cases)
apply_gsettings() {
    local user=$(detect_user)
    local user_id=$(id -u "$user")

    if ! command_exists gsettings; then
        log_warn "gsettings is unavailable; GTK settings files still provide the configured theme"
        return 0
    fi

    if [ "$EUID" -eq 0 ]; then
        if ! sudo -u "$user" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$user_id/bus" gsettings "$@"; then
            log_warn "Could not apply live GTK setting with gsettings: $*"
        fi
    else
        if ! gsettings "$@"; then
            log_warn "Could not apply live GTK setting with gsettings: $*"
        fi
    fi
}

# Apply GTK theme settings
apply_gtk_theme() {
    log_info "Applying GTK theme settings..."

    # Apply theme settings via gsettings
    apply_gsettings set org.gnome.desktop.interface gtk-theme 'catppuccin-mocha-mauve-standard+default'
    apply_gsettings set org.gnome.desktop.interface icon-theme 'Tela-purple-dark'
    apply_gsettings set org.gnome.desktop.interface cursor-theme 'Bibata-Modern-Ice'
    apply_gsettings set org.gnome.desktop.interface font-name 'Inter Variable 10'
    apply_gsettings set org.gnome.desktop.interface cursor-size 24

    log_success "GTK theme configured; live settings are applied when a user session is available"
}

# Create GTK2 configuration
create_gtk2_config() {
    local user_home=$(get_user_home)
    local gtkrc="$user_home/.gtkrc-2.0"

    log_info "Creating GTK2 configuration..."

    backup_theme_target "$gtkrc" || return 1
    cat > "$gtkrc" << 'EOFGTK2' || return 1
gtk-theme-name="catppuccin-mocha-mauve-standard+default"
gtk-icon-theme-name="Tela-purple-dark"
gtk-font-name="Inter Variable 10"
gtk-cursor-theme-name="Bibata-Modern-Ice"
gtk-cursor-theme-size=24
EOFGTK2

    # Fix ownership if running as root
    if [ "$EUID" -eq 0 ]; then
        local user=$(detect_user)
        chown "$user:$user" "$gtkrc" || return 1
    fi

    log_success "GTK2 configuration created"
}

# Set default cursor theme
set_cursor_theme() {
    local user_home=$(get_user_home)
    local icons_dir="$user_home/.icons/default"

    log_info "Setting default cursor theme..."

    mkdir -p "$icons_dir" || return 1
    backup_theme_target "$icons_dir/index.theme" || return 1

    cat > "$icons_dir/index.theme" << 'EOFCURSOR' || return 1
[Icon Theme]
Inherits=Bibata-Modern-Ice
EOFCURSOR

    # Fix ownership if running as root
    if [ "$EUID" -eq 0 ]; then
        local user=$(detect_user)
        chown -R "$user:$user" "$user_home/.icons" || return 1
    fi

    log_success "Default cursor theme set"
}

# Create Xresources for cursor
create_xresources() {
    local user_home=$(get_user_home)
    local xresources="$user_home/.Xresources"

    log_info "Creating Xresources for cursor..."

    backup_theme_target "$xresources" || return 1
    cat > "$xresources" << 'EOFXRES' || return 1
Xcursor.theme: Bibata-Modern-Ice
Xcursor.size: 24
EOFXRES

    # Fix ownership if running as root
    if [ "$EUID" -eq 0 ]; then
        local user=$(detect_user)
        chown "$user:$user" "$xresources" || return 1
    fi

    log_success "Xresources created"
}

# Setup wallpaper symlinks
setup_wallpapers() {
    local repo_dir="$1"
    local install_hyprland="$2"
    local install_niri="$3"
    local user_home=$(get_user_home)
    local user=$(detect_user)

    log_info "Setting up wallpapers..."

    local wallpaper_source="$repo_dir/assets/wallpapers/main-wallpaper.jpg"
    if [ ! -f "$wallpaper_source" ]; then
        log_error "Required default wallpaper not found: $wallpaper_source"
        return 1
    fi

    # Setup for Hyprland
    if [ "$install_hyprland" = "true" ]; then
        local hypr_wallpaper_dir="$user_home/.config/hypr/wallpapers"
        mkdir -p "$hypr_wallpaper_dir" || return 1
        ln -sf "$wallpaper_source" "$hypr_wallpaper_dir/main-wallpaper.jpg" || return 1
        ln -sf "$wallpaper_source" "$hypr_wallpaper_dir/main-wallpaper.png" || return 1
        ln -sf "$wallpaper_source" "$hypr_wallpaper_dir/wallpaper.png" || return 1

        if [ "$EUID" -eq 0 ]; then
            chown -h "$user:$user" "$hypr_wallpaper_dir/main-wallpaper.jpg" || return 1
            chown -h "$user:$user" "$hypr_wallpaper_dir/main-wallpaper.png" || return 1
            chown -h "$user:$user" "$hypr_wallpaper_dir/wallpaper.png" || return 1
            chown "$user:$user" "$hypr_wallpaper_dir" || return 1
        fi

        log_success "Hyprland wallpaper linked"
    fi

    # Setup for Niri
    if [ "$install_niri" = "true" ]; then
        local deployed_wallpaper="$user_home/.config/donarch/assets/wallpapers/main-wallpaper.jpg"
        local dms_session_state="$user_home/.local/state/dms/session.json"
        if [ ! -f "$deployed_wallpaper" ]; then
            log_error "Default wallpaper is not available at the Niri startup path: $deployed_wallpaper"
            return 1
        fi

        if [ ! -e "$dms_session_state" ] && [ ! -L "$dms_session_state" ]; then
            if ! command_exists jq; then
                log_error "jq is required to initialize DMS with the default login wallpaper"
                return 1
            fi
            mkdir -p "$(dirname "$dms_session_state")" || return 1
            if ! jq -n --arg wallpaper "$deployed_wallpaper" \
                '{wallpaperPath: $wallpaper}' > "$dms_session_state"; then
                rm -f -- "$dms_session_state"
                log_error "Could not initialize the DMS wallpaper state"
                return 1
            fi
            log_success "Initialized DMS with the default wallpaper for the desktop and login screen"
        fi

        log_success "Niri default wallpaper is available at $deployed_wallpaper"
    fi
}

# Main theme application function
apply_themes() {
    local repo_dir="$1"
    local install_hyprland="$2"
    local install_niri="$3"

    log_step "Applying Themes"

    apply_gtk_theme || return 1
    create_gtk2_config || return 1
    set_cursor_theme || return 1
    create_xresources || return 1
    setup_wallpapers "$repo_dir" "$install_hyprland" "$install_niri" || return 1

    log_success "Themes applied successfully"
    echo ""
    log_info "Theme changes will take full effect after logging out and back in"
}
