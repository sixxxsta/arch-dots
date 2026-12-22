#!/usr/bin/env bash
# Dotfiles deployment functions for donarch installer

# Source utils for logging
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/utils.sh"

# Create a symlink, preserving any existing target as a backup.
create_symlink() {
    local source="$1"
    local target="$2"
    local backup

    # Create parent directory if it doesn't exist
    local target_dir=$(dirname "$target")
    if ! mkdir -p "$target_dir"; then
        log_error "Could not create target directory: $target_dir"
        return 1
    fi

    if [ -L "$target" ] && [ "$(readlink "$target")" = "$source" ]; then
        return 0
    fi

    if [ -e "$target" ] || [ -L "$target" ]; then
        backup="$target.backup-$(date +%Y%m%d_%H%M%S)"
        if [ -e "$backup" ] || [ -L "$backup" ]; then
            log_error "Backup path already exists: $backup"
            return 1
        fi
        if ! mv -- "$target" "$backup"; then
            log_error "Could not back up existing target: $target"
            return 1
        fi
        log_warn "Existing target backed up to: $backup"
    fi

    if ! ln -s "$source" "$target"; then
        log_error "Could not create symlink: $target"
        return 1
    fi

    return 0
}

# Deploy assets directory
deploy_assets() {
    local repo_dir="$1"
    local user_home=$(get_user_home)
    local config_dir="$user_home/.config"

    log_info "Deploying assets..."

    if [ -d "$repo_dir/assets" ]; then
        create_symlink "$repo_dir/assets" "$config_dir/donarch/assets" || return 1
        log_success "Assets linked to $config_dir/donarch/assets"
    fi
}

# Deploy shared configurations
deploy_shared_configs() {
    local repo_dir="$1"
    local user_home=$(get_user_home)
    local config_dir="$user_home/.config"

    log_info "Deploying shared configurations..."

    local shared_configs=(
        "kitty"
        "zsh"
        "nvim"
        "gtk-3.0"
        "gtk-4.0"
        "noctalia"
        "shell-switch"
    )

    for config in "${shared_configs[@]}"; do
        if [ -d "$repo_dir/configs/shared/$config" ]; then
            if [ "$config" = "shell-switch" ]; then
                log_info "Linking $config..."
                create_symlink "$repo_dir/configs/shared/$config" "$config_dir/$config" || return 1

                # Ensure shell-switch binary is available in PATH
                if [ -f "$repo_dir/configs/shared/$config/shell-switch" ]; then
                    chmod +x "$repo_dir/configs/shared/$config/shell-switch" 2>/dev/null || true
                    mkdir -p "$user_home/.local/bin"
                    create_symlink "$repo_dir/configs/shared/$config/shell-switch" "$user_home/.local/bin/shell-switch" || return 1
                    log_success "shell-switch linked to $user_home/.local/bin/shell-switch"
                else
                    log_warn "shell-switch executable not found in shared config; skipping ~/.local/bin link"
                fi
            elif [ "$config" = "zsh" ]; then
                log_info "Linking Zsh config..."
                create_symlink "$repo_dir/configs/shared/zsh" "$config_dir/zsh" || return 1
                create_symlink "$repo_dir/configs/shared/zsh/.zshrc" "$user_home/.zshrc" || return 1
            else
                log_info "Linking $config..."
                create_symlink "$repo_dir/configs/shared/$config" "$config_dir/$config" || return 1
            fi
        fi
    done

    # Flameshot needs a user-specific absolute save path, so generate it instead of symlinking.
    if [ -d "$repo_dir/configs/shared/flameshot" ]; then
        log_info "Processing flameshot config with path expansion..."
        mkdir -p "$config_dir/flameshot"
        if [ -f "$repo_dir/configs/shared/flameshot/flameshot.ini" ]; then
            sed "s|\$HOME|$user_home|g; s|~|$user_home|g" "$repo_dir/configs/shared/flameshot/flameshot.ini" > "$config_dir/flameshot/flameshot.ini"
        fi
    fi

    # Handle Qt configs separately to process $HOME variable
    for qt_config in "qt5ct" "qt6ct"; do
        if [ -d "$repo_dir/configs/shared/$qt_config" ]; then
            log_info "Processing $qt_config config with path expansion..."
            mkdir -p "$config_dir/$qt_config"
            if [ -f "$repo_dir/configs/shared/$qt_config/${qt_config}.conf" ]; then
                sed "s|\$HOME|$user_home|g" "$repo_dir/configs/shared/$qt_config/${qt_config}.conf" > "$config_dir/$qt_config/${qt_config}.conf"
            fi
            # Copy other files if they exist
            find "$repo_dir/configs/shared/$qt_config" -type f ! -name "${qt_config}.conf" -exec cp {} "$config_dir/$qt_config/" \; 2>/dev/null || true
        fi
    done

    # Handle fastfetch separately to process $HOME variable
    if [ -d "$repo_dir/configs/shared/fastfetch" ]; then
        log_info "Processing fastfetch config with path expansion..."
        mkdir -p "$config_dir/fastfetch"
        if [ -f "$repo_dir/configs/shared/fastfetch/config.jsonc" ]; then
            sed "s|\$HOME|$user_home|g" "$repo_dir/configs/shared/fastfetch/config.jsonc" > "$config_dir/fastfetch/config.jsonc"
        fi
        # Copy other fastfetch files if they exist
        find "$repo_dir/configs/shared/fastfetch" -type f ! -name "config.jsonc" -exec cp {} "$config_dir/fastfetch/" \; 2>/dev/null || true
    fi

    log_success "Shared configurations deployed"
}

# Install and enable a user timer that only checks for available updates.
deploy_update_notifier() {
    local repo_dir="$1"
    local user_home
    local unit_dir
    local bin_dir

    user_home="$(get_user_home)"
    unit_dir="$user_home/.config/systemd/user"
    bin_dir="$user_home/.local/bin"

    create_symlink "$repo_dir/scripts/check-updates.sh" "$bin_dir/arch-dots-check-updates" || return 1
    create_symlink "$repo_dir/systemd/user/arch-dots-update-check.service" "$unit_dir/arch-dots-update-check.service" || return 1
    create_symlink "$repo_dir/systemd/user/arch-dots-update-check.timer" "$unit_dir/arch-dots-update-check.timer" || return 1

    if ! systemctl --user daemon-reload; then
        log_warn "Could not reload user systemd; enable the update timer after logging in"
        return 0
    fi

    if ! systemctl --user enable --now arch-dots-update-check.timer; then
        log_warn "Could not enable the update timer; run systemctl --user enable --now arch-dots-update-check.timer"
        return 0
    fi

    log_success "Daily update notifications enabled (updates are never installed automatically)"
}

# Enable user audio services so PipeWire is ready at the first desktop login.
enable_user_audio() {
    if ! systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service; then
        log_error "Could not enable PipeWire user services"
        log_info "Run 'systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service' from your desktop user session"
        return 1
    fi

    log_success "PipeWire audio services enabled for the current user"
}

# Deploy Hyprland configurations
deploy_hyprland_configs() {
    local repo_dir="$1"
    local user_home=$(get_user_home)
    local config_dir="$user_home/.config"

    log_info "Deploying Hyprland configurations..."

    # Link hypr directory
    if [ -d "$repo_dir/configs/hyprland/hypr" ]; then
        log_info "Linking Hyprland configs..."
        create_symlink "$repo_dir/configs/hyprland/hypr" "$config_dir/hypr" || return 1
    fi

    # Link zed directory
    if [ -d "$repo_dir/configs/hyprland/zed" ]; then
        log_info "Linking Zed editor configs..."
        create_symlink "$repo_dir/configs/hyprland/zed" "$config_dir/zed" || return 1
    fi

    log_success "Hyprland configurations deployed"
}

# Deploy Niri configurations
deploy_niri_configs() {
    local repo_dir="$1"
    local user_home=$(get_user_home)
    local config_dir="$user_home/.config"

    log_info "Deploying Niri configurations..."

    # Link niri directory
    if [ -d "$repo_dir/configs/niri/niri" ]; then
        log_info "Linking Niri configs..."
        create_symlink "$repo_dir/configs/niri/niri" "$config_dir/niri" || return 1
    fi

    log_success "Niri configurations deployed"
}

# Merge DMS settings (base + compositor-specific)
merge_dms_configs() {
    local repo_dir="$1"
    local compositor="$2"  # "hyprland" or "niri"
    local selected_shell="${3:-dms}"  # "dms" or "noctalia"
    local user_home=$(get_user_home)
    local config_dir="$user_home/.config"
    local dms_dir="$config_dir/DankMaterialShell"

    log_info "Merging DMS configurations for $compositor..."

    # Check if jq is installed
    if ! command_exists jq; then
        log_warn "jq not installed, falling back to direct copy"
        create_symlink "$repo_dir/configs/$compositor/DankMaterialShell" "$dms_dir" || return 1
        return 0
    fi

    local base_settings="$repo_dir/configs/shared/DankMaterialShell/settings.json"
    local compositor_settings="$repo_dir/configs/$compositor/DankMaterialShell/settings.json"

    if [ ! -f "$base_settings" ]; then
        log_warn "Base DMS settings not found, using compositor settings only"
        create_symlink "$repo_dir/configs/$compositor/DankMaterialShell" "$dms_dir" || return 1
        return 0
    fi

    if [ ! -f "$compositor_settings" ]; then
        log_warn "Compositor-specific DMS settings not found, using base settings only"
        create_symlink "$repo_dir/configs/shared/DankMaterialShell" "$dms_dir" || return 1
        return 0
    fi

    # Create DMS directory
    mkdir -p "$dms_dir"

    # Merge JSON files with jq and replace hardcoded paths
    jq -s '.[0] * .[1]' "$base_settings" "$compositor_settings" | \
        sed "s|\$HOME|$user_home|g" | \
        sed "s|\"customThemeFile\": \"themes/catppuccin/theme.json\"|\"customThemeFile\": \"$dms_dir/themes/catppuccin/theme.json\"|g" | \
        sed "s|/home/don/bd-configs/assets|$config_dir/donarch/assets|g" | \
        sed "s|/home/don/.config/arch-config/modules/bdots-hypr|$config_dir/donarch/assets|g" \
        > "$dms_dir/settings.json"

    # Copy other DMS files from compositor-specific directory
    if [ -d "$repo_dir/configs/$compositor/DankMaterialShell/themes" ]; then
        cp -r "$repo_dir/configs/$compositor/DankMaterialShell/themes" "$dms_dir/"
    fi

    # Also copy from shared if they exist
    if [ -d "$repo_dir/configs/shared/DankMaterialShell/themes" ]; then
        cp -r "$repo_dir/configs/shared/DankMaterialShell/themes" "$dms_dir/" 2>/dev/null || true
    fi

    # Copy any CSS files
    cp "$repo_dir/configs/shared/DankMaterialShell"/*.css "$dms_dir/" 2>/dev/null || true
    cp "$repo_dir/configs/$compositor/DankMaterialShell"/*.css "$dms_dir/" 2>/dev/null || true

    log_success "DMS configurations merged"
}

# Configure shell startup for compositors
configure_shell_startup() {
    local repo_dir="$1"
    local compositor="$2"  # "hyprland" or "niri"
    local selected_shell="${3:-dms}"
    local user_home=$(get_user_home)
    local config_dir="$user_home/.config"

    log_info "Configuring $compositor startup for $selected_shell shell..."

    local shell_name
    local launch_cmd
    local launcher_cmd

    shell_name="Dank Material Shell"
    launch_cmd="dms run"
    launcher_cmd="dms ipc call spotlight toggle"

    if [ "$compositor" = "hyprland" ]; then
        # Create hyprland shell startup config
        local hypr_config_dir="$config_dir/hypr"
        mkdir -p "$hypr_config_dir"

        # Generate shell-start.conf
        cat > "$hypr_config_dir/shell-start.conf" << EOF
# Shell Switcher - Startup Configuration
# This file is managed by shell-switch - manual edits will be overwritten
# Current shell: ${shell_name}

    exec-once = dms run
EOF

        # Generate shell-binds.conf
        cat > "$hypr_config_dir/shell-binds.conf" << EOF
# Shell Switcher - Keybindings
# This file is managed by shell-switch - manual edits will be overwritten
# Current shell: ${shell_name}

# Application launcher
    bind = SUPER, Space, exec, dms ipc call spotlight toggle
EOF

        log_success "Hyprland shell configuration created"

    elif [ "$compositor" = "niri" ]; then
        # Create niri shell startup config
        local niri_config_dir="$config_dir/niri"
        mkdir -p "$niri_config_dir"

        # Generate shell-switcher-startup.kdl
        cat > "$niri_config_dir/shell-switcher-startup.kdl" << EOF
// Shell Switcher - Startup Configuration
// This file is managed by shell-switch - manual edits will be overwritten
// Current shell: ${shell_name}

spawn-at-startup "dms" "run"
EOF

        # Generate shell-switcher-binds.kdl
        cat > "$niri_config_dir/shell-switcher-binds.kdl" << EOF
// Shell Switcher - Keybindings
// This file is managed by shell-switch - manual edits will be overwritten
// Current shell: ${shell_name}

binds {
    // === MANAGED BY SHELL-SWITCH - DO NOT EDIT THIS SECTION ===

    // App Launcher for ${shell_name}
    Mod+Space hotkey-overlay-title="Open ${shell_name} Launcher" {
        spawn "dms" "ipc" "call" "spotlight" "toggle";
    }

    // Shell Switcher
    Ctrl+Shift+S hotkey-overlay-title="Switch Desktop Shell" {
        spawn "kitty" "--class=floating-kitty" "shell-switch";
    }

    // === END MANAGED SECTION ===
}
EOF

        log_success "Niri shell configuration created"
    fi
}

# Main deployment function
deploy_configurations() {
    local repo_dir="$1"
    local install_hyprland="$2"
    local install_niri="$3"
    local selected_shell="${4:-dms}"

    log_step "Deploying Configurations"

    # Deploy assets first
    deploy_assets "$repo_dir" || return 1

    # Always deploy shared configs
    deploy_shared_configs "$repo_dir" || return 1
    enable_user_audio || return 1
    deploy_update_notifier "$repo_dir" || return 1

    # Deploy compositor-specific configs
    if [ "$install_hyprland" = "true" ]; then
        deploy_hyprland_configs "$repo_dir" || return 1
        configure_shell_startup "$repo_dir" "hyprland" "$selected_shell"
        merge_dms_configs "$repo_dir" "hyprland" "$selected_shell" || return 1
    fi

    if [ "$install_niri" = "true" ]; then
        deploy_niri_configs "$repo_dir" || return 1
        configure_shell_startup "$repo_dir" "niri" "$selected_shell"
        # If both are installed and we already merged for hyprland, skip niri merge
        # Or we could merge both - for now, prefer the first one selected
        if [ "$install_hyprland" != "true" ]; then
            merge_dms_configs "$repo_dir" "niri" "$selected_shell" || return 1
        fi
    fi

    log_success "All configurations deployed successfully"
}
