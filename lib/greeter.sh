#!/usr/bin/env bash
# greetd and DMS greeter setup functions for donarch installer

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/utils.sh"

remove_legacy_niri_dms_session() {
    local session_file="${DMS_LEGACY_SESSION_FILE:-/usr/share/wayland-sessions/niri-dms.desktop}"

    if [[ -e "$session_file" ]]; then
        if ! sudo rm -- "$session_file"; then
            log_error "Could not remove the obsolete duplicate Niri session: $session_file"
            return 1
        fi
        log_success "Removed the obsolete duplicate Niri session"
    fi
}

setup_greeter() {
    log_step "Setting Up DMS Login Screen"

    if ! command_exists dms-greeter; then
        log_error "dms-greeter is missing; install the dux-greeter-git package first"
        return 1
    fi
    if ! command_exists niri; then
        log_error "Niri is missing; DMS Greeter cannot start the configured session"
        return 1
    fi

    log_info "Configuring greetd with the official DMS Greeter and syncing the DMS theme and wallpaper..."
    if ! dms-greeter install --yes --compositor niri; then
        log_error "DMS Greeter installation or configuration failed"
        return 1
    fi

    remove_legacy_niri_dms_session || return 1

    log_success "DMS Greeter configured for Niri"
}
