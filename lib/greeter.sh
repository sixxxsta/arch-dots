#!/usr/bin/env bash
# greetd/regreet display manager setup functions for donarch installer

# Source utils for logging
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/utils.sh"

# Disable conflicting display managers and getty
disable_other_display_managers() {
    log_info "Checking for conflicting display managers..."

    local disabled_any=false
    for dm in gdm sddm lightdm lxdm ly; do
        if systemctl is-enabled "${dm}.service" &>/dev/null; then
            log_warn "Disabling ${dm} display manager..."
            if ! sudo systemctl disable "${dm}.service"; then
                log_error "Could not disable conflicting ${dm}.service"
                return 1
            fi
            disabled_any=true
        fi
    done

    # Disable getty@tty1 to allow greetd to use it
    if systemctl is-enabled getty@tty1.service &>/dev/null; then
        log_warn "Disabling getty@tty1.service for greetd..."
        if ! sudo systemctl disable getty@tty1.service; then
            log_error "Could not disable getty@tty1.service"
            return 1
        fi
        disabled_any=true
    fi

    if [ "$disabled_any" = false ]; then
        log_info "No conflicting display managers found"
    else
        log_success "Conflicting display managers disabled"
    fi
}

# Enable greetd service
enable_greetd() {
    log_info "Enabling greetd display manager service..."

    if systemctl is-enabled greetd.service &>/dev/null; then
        log_info "greetd is already enabled"
    else
        if ! sudo systemctl enable greetd.service; then
            log_error "Could not enable greetd.service"
            return 1
        fi
        log_success "greetd service enabled"
    fi
}

# Configure greetd/regreet
configure_greetd() {
    local wallpaper_source="${1:-$SCRIPT_DIR/../assets/wallpapers/main-wallpaper.jpg}"
    local greeter_wallpaper="/usr/share/backgrounds/arch-dots-login.jpg"

    log_info "Configuring greetd with regreet..."

    if [ ! -f "$wallpaper_source" ]; then
        log_error "Login wallpaper is missing: $wallpaper_source"
        return 1
    fi

    sudo mkdir -p /etc/greetd || return 1
    sudo install -D -m 0644 "$wallpaper_source" "$greeter_wallpaper" || return 1
    sudo tee /usr/local/bin/start-regreet > /dev/null << 'EOF' || return 1
#!/bin/sh
exec /usr/bin/cage -s -- /usr/bin/regreet --style /etc/greetd/regreet.css
EOF
    sudo chmod +x /usr/local/bin/start-regreet || return 1

    sudo tee /etc/greetd/config.toml > /dev/null << 'EOF' || return 1
[terminal]
vt = 1

[default_session]
command = "/usr/local/bin/start-regreet"
user = "greeter"
EOF

    sudo tee /etc/greetd/regreet.toml > /dev/null << 'EOF' || return 1
skip_selection = false

[background]
path = "/usr/share/backgrounds/arch-dots-login.jpg"
fit = "Cover"

[GTK]
application_prefer_dark_theme = true
cursor_theme_name = "Bibata-Modern-Ice"
cursor_blink = true
font_name = "Sans 11"
icon_theme_name = "Tela-purple-dark"
theme_name = "catppuccin-mocha-mauve-standard+default"

[appearance]
greeting_msg = "Welcome to Arch Dots"

[widget.clock]
format = "%A, %d %B  %H:%M"
EOF

    sudo tee /etc/greetd/regreet.css > /dev/null << 'EOF' || return 1
window {
    color: #cdd6f4;
}

button {
    color: #cdd6f4;
    background-color: rgba(30, 30, 46, 0.88);
    border: 1px solid #45475a;
    border-radius: 12px;
}

entry {
    color: #cdd6f4;
    background-color: rgba(24, 24, 37, 0.94);
    border: 1px solid #cba6f7;
    border-radius: 10px;
}
EOF

    log_success "greetd/regreet configuration complete"
}

# Create the only supported session: Niri with DMS.
create_session_files() {
    log_info "Creating the Niri (DMS) session file..."

    sudo mkdir -p /usr/share/wayland-sessions || return 1
    sudo tee /usr/share/wayland-sessions/niri-dms.desktop > /dev/null << 'EOFNIRI' || return 1
[Desktop Entry]
Name=Niri (DMS)
Comment=Niri with DankMaterialShell
Exec=niri-session
Type=Application
EOFNIRI
    log_success "Niri (DMS) session file created"
}

# Main greeter setup function
setup_greeter() {
    local repo_dir="${1:-$SCRIPT_DIR/..}"
    local login_wallpaper="$repo_dir/assets/wallpapers/main-wallpaper.jpg"

    log_step "Setting Up Display Manager"

    log_info "This step requires sudo privileges to configure the display manager"
    echo ""

    if ! command_exists cage || ! command_exists regreet; then
        log_error "cage and regreet must be installed before configuring greetd"
        return 1
    fi
    if ! command_exists niri-session; then
        log_error "niri-session is missing; the Niri login session cannot be started"
        return 1
    fi

    configure_greetd "$login_wallpaper" || return 1
    create_session_files || return 1
    disable_other_display_managers || return 1
    enable_greetd || return 1

    echo ""
    log_success "Display manager setup complete!"
    echo ""
    log_info "Configured login session: Niri (DMS)"
    echo ""
    log_warn "You will need to reboot to use the new display manager"
}
