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
    log_info "Configuring greetd with regreet..."

    sudo mkdir -p /etc/greetd || return 1
    sudo tee /usr/local/bin/start-regreet > /dev/null << 'EOF' || return 1
#!/bin/sh
exec /usr/bin/cage -s -- /usr/bin/regreet
EOF
    sudo chmod +x /usr/local/bin/start-regreet || return 1

    sudo tee /etc/greetd/config.toml > /dev/null << 'EOF' || return 1
[terminal]
vt = 1

[default_session]
command = "/usr/local/bin/start-regreet"
user = "greeter"
EOF

    # Copy regreet sample config if available for a nicer default theme
    if [ -f /usr/share/doc/greetd-regreet/regreet.sample.toml ]; then
        sudo cp /usr/share/doc/greetd-regreet/regreet.sample.toml /etc/greetd/regreet.toml || return 1
    fi

    log_success "greetd/regreet configuration complete"
}

# Create Wayland session desktop files
create_session_files() {
    local install_hyprland="$1"
    local install_niri="$2"
    local selected_shell="${3:-noctalia}"

    log_info "Creating Wayland session files..."

    sudo mkdir -p /usr/share/wayland-sessions || return 1

    # Create Hyprland session file
    if [ "$install_hyprland" = "true" ]; then
        local shell_name="Noctalia"
        [ "$selected_shell" = "dms" ] && shell_name="DMS"
        sudo tee /usr/share/wayland-sessions/hyprland-dms.desktop > /dev/null << EOFHYPR || return 1
[Desktop Entry]
Name=Hyprland (${shell_name})
Comment=Hyprland with ${shell_name} shell
Exec=Hyprland
Type=Application
EOFHYPR
        log_success "Hyprland session file created"
    fi

    # Create Niri session file
    if [ "$install_niri" = "true" ]; then
        local shell_name="Noctalia"
        [ "$selected_shell" = "dms" ] && shell_name="DMS"
        sudo tee /usr/share/wayland-sessions/niri-dms.desktop > /dev/null << EOFNIRI || return 1
[Desktop Entry]
Name=Niri (${shell_name})
Comment=Niri with ${shell_name} shell
Exec=niri-session
Type=Application
EOFNIRI
        log_success "Niri session file created"
    fi
}

# Main greeter setup function
setup_greeter() {
    local install_hyprland="$1"
    local install_niri="$2"
    local selected_shell="${3:-noctalia}"

    log_step "Setting Up Display Manager"

    log_info "This step requires sudo privileges to configure the display manager"
    echo ""

    if ! command_exists cage || ! command_exists regreet; then
        log_error "cage and regreet must be installed before configuring greetd"
        return 1
    fi
    if [ "$install_niri" = "true" ] && ! command_exists niri-session; then
        log_error "niri-session is missing; the Niri login session cannot be started"
        return 1
    fi

    configure_greetd || return 1
    create_session_files "$install_hyprland" "$install_niri" "$selected_shell" || return 1
    disable_other_display_managers || return 1
    enable_greetd || return 1

    echo ""
    log_success "Display manager setup complete!"
    echo ""
    log_info "Session selection:"
    local shell_name="Noctalia"
    [ "$selected_shell" = "dms" ] && shell_name="DMS"
    [ "$install_hyprland" = "true" ] && echo "  • Hyprland (${shell_name}) - Available at login"
    [ "$install_niri" = "true" ] && echo "  • Niri (${shell_name}) - Available at login"
    echo ""
    log_warn "You will need to reboot to use the new display manager"
}
