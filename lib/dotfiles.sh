#!/usr/bin/env bash
# Dotfiles deployment functions for donarch installer

# Source utils for logging
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/utils.sh"

backup_existing_file() {
    local target="$1"
    local backup

    if [ ! -e "$target" ] && [ ! -L "$target" ]; then
        return 0
    fi

    backup="$target.backup-$(date +%Y%m%d_%H%M%S)"
    if [ -e "$backup" ] || [ -L "$backup" ]; then
        log_error "Configuration backup already exists: $backup"
        return 1
    fi

    if ! mv -- "$target" "$backup"; then
        log_error "Could not back up existing configuration: $target"
        return 1
    fi

    log_warn "Existing configuration backed up to: $backup"
}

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

    if [ ! -d "$repo_dir/assets/wallpapers" ]; then
        log_error "Wallpaper assets are missing: $repo_dir/assets/wallpapers"
        return 1
    fi

    create_symlink "$repo_dir/assets" "$config_dir/donarch/assets" || return 1
    log_success "Assets linked to $config_dir/donarch/assets"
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
    )

    for config in "${shared_configs[@]}"; do
        if [ ! -d "$repo_dir/configs/shared/$config" ]; then
            log_error "Required shared configuration is missing: $repo_dir/configs/shared/$config"
            return 1
        fi

        if [ "$config" = "zsh" ]; then
            if [ ! -f "$repo_dir/configs/shared/zsh/.zshrc" ]; then
                log_error "Required Zsh startup configuration is missing"
                return 1
            fi
            log_info "Linking Zsh config..."
            create_symlink "$repo_dir/configs/shared/zsh" "$config_dir/zsh" || return 1
            create_symlink "$repo_dir/configs/shared/zsh/.zshrc" "$user_home/.zshrc" || return 1
        else
            log_info "Linking $config..."
            create_symlink "$repo_dir/configs/shared/$config" "$config_dir/$config" || return 1
        fi
    done

    # Flameshot needs a user-specific absolute save path, so generate it instead of symlinking.
    if [ ! -f "$repo_dir/configs/shared/flameshot/flameshot.ini" ]; then
        log_error "Required Flameshot configuration is missing"
        return 1
    fi
    log_info "Processing flameshot config with path expansion..."
    mkdir -p "$config_dir/flameshot" || return 1
    backup_existing_file "$config_dir/flameshot/flameshot.ini" || return 1
    sed "s|\$HOME|$user_home|g; s|~|$user_home|g" "$repo_dir/configs/shared/flameshot/flameshot.ini" > "$config_dir/flameshot/flameshot.ini" || return 1

    # Handle Qt configs separately to process $HOME variable
    for qt_config in "qt5ct" "qt6ct"; do
        if [ ! -f "$repo_dir/configs/shared/$qt_config/${qt_config}.conf" ]; then
            log_error "Required $qt_config configuration is missing"
            return 1
        fi
        log_info "Processing $qt_config config with path expansion..."
        mkdir -p "$config_dir/$qt_config" || return 1
        backup_existing_file "$config_dir/$qt_config/${qt_config}.conf" || return 1
        sed "s|\$HOME|$user_home|g" "$repo_dir/configs/shared/$qt_config/${qt_config}.conf" > "$config_dir/$qt_config/${qt_config}.conf" || return 1
        local source_file
        local relative_file
        local target_file
        while IFS= read -r -d '' source_file; do
            [ "$source_file" = "$repo_dir/configs/shared/$qt_config/${qt_config}.conf" ] && continue
            relative_file="${source_file#"$repo_dir/configs/shared/$qt_config/"}"
            target_file="$config_dir/$qt_config/$relative_file"
            mkdir -p "$(dirname "$target_file")" || return 1
            backup_existing_file "$target_file" || return 1
            cp -- "$source_file" "$target_file" || return 1
        done < <(find "$repo_dir/configs/shared/$qt_config" -type f -print0)
    done

    # Handle fastfetch separately to process $HOME variable
    if [ ! -f "$repo_dir/configs/shared/fastfetch/config.jsonc" ]; then
        log_error "Required Fastfetch configuration is missing"
        return 1
    fi
    log_info "Processing fastfetch config with path expansion..."
    mkdir -p "$config_dir/fastfetch" || return 1
    backup_existing_file "$config_dir/fastfetch/config.jsonc" || return 1
    sed "s|\$HOME|$user_home|g" "$repo_dir/configs/shared/fastfetch/config.jsonc" > "$config_dir/fastfetch/config.jsonc" || return 1
    local fastfetch_file
    while IFS= read -r -d '' fastfetch_file; do
        [ "$fastfetch_file" = "$repo_dir/configs/shared/fastfetch/config.jsonc" ] && continue
        backup_existing_file "$config_dir/fastfetch/${fastfetch_file##*/}" || return 1
        cp -- "$fastfetch_file" "$config_dir/fastfetch/" || return 1
    done < <(find "$repo_dir/configs/shared/fastfetch" -type f -print0)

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
    if [ ! -d "$repo_dir/configs/niri/niri" ]; then
        log_error "Niri configuration directory is missing: $repo_dir/configs/niri/niri"
        return 1
    fi

    log_info "Linking Niri configs..."
    create_symlink "$repo_dir/configs/niri/niri" "$config_dir/niri" || return 1

    log_success "Niri configurations deployed"
}

# Keep the old DMS config directory out of the v2 config lookup path without
# deleting user data. DMS 2.x reads ~/.config/dms.
archive_legacy_dms_config() {
    local config_dir="$1"
    local legacy_dir="$config_dir/DankMaterialShell"
    local backup

    if [ ! -e "$legacy_dir" ] && [ ! -L "$legacy_dir" ]; then
        return 0
    fi

    backup="$legacy_dir.backup-$(date +%Y%m%d_%H%M%S%N)"
    if [ -e "$backup" ] || [ -L "$backup" ]; then
        log_error "Legacy DMS config backup already exists: $backup"
        return 1
    fi
    if ! mv -- "$legacy_dir" "$backup"; then
        log_error "Could not archive legacy DMS config directory: $legacy_dir"
        return 1
    fi

    log_warn "Archived legacy DMS 1.x config to $backup; DMS 2.x uses $config_dir/dms"
}

# Merge DMS settings (base + compositor-specific)
merge_dms_configs() {
    local repo_dir="$1"
    local compositor="$2"  # "hyprland" or "niri"
    local user_home=$(get_user_home)
    local config_dir="$user_home/.config"
    local dms_dir="$config_dir/dms"
    local base_settings="$repo_dir/configs/shared/DankMaterialShell/settings.json"
    local compositor_settings="$repo_dir/configs/$compositor/DankMaterialShell/settings.json"
    local theme_source="$repo_dir/configs/$compositor/DankMaterialShell/themes"
    local temp_settings
    local processed_settings
    local backup=""

    log_info "Merging DMS configurations for $compositor..."

    if ! command_exists jq; then
        log_error "jq is required to safely merge DMS settings"
        return 1
    fi

    if [ ! -f "$base_settings" ] || [ ! -f "$compositor_settings" ]; then
        log_error "Required DMS settings are missing for $compositor"
        return 1
    fi

    if [ ! -d "$theme_source" ]; then
        theme_source="$repo_dir/configs/shared/DankMaterialShell/themes"
    fi
    if [ ! -f "$theme_source/catppuccin/theme.json" ]; then
        log_error "Catppuccin DMS theme is missing: $theme_source/catppuccin/theme.json"
        return 1
    fi

    mkdir -p "$dms_dir" || return 1
    if ! cp -R "$theme_source" "$dms_dir/"; then
        log_error "Could not deploy DMS themes from $theme_source"
        return 1
    fi

    temp_settings="$(mktemp "$dms_dir/.settings.json.XXXXXX")" || return 1
    processed_settings="$(mktemp "$dms_dir/.settings.processed.XXXXXX")" || {
        rm -f -- "$temp_settings"
        return 1
    }

    if ! jq -s '.[0] * .[1]' "$base_settings" "$compositor_settings" > "$temp_settings"; then
        log_error "Could not merge DMS settings"
        rm -f -- "$temp_settings" "$processed_settings"
        return 1
    fi

    if ! sed "s|\$HOME|$user_home|g; s|\"customThemeFile\": \"themes/catppuccin/theme.json\"|\"customThemeFile\": \"$dms_dir/themes/catppuccin/theme.json\"|g; s|/home/don/bd-configs/assets|$config_dir/donarch/assets|g; s|/home/don/.config/arch-config/modules/bdots-hypr|$config_dir/donarch/assets|g" \
        "$temp_settings" > "$processed_settings"; then
        log_error "Could not expand paths in merged DMS settings"
        rm -f -- "$temp_settings" "$processed_settings"
        return 1
    fi

    if ! jq -e --arg theme "$dms_dir/themes/catppuccin/theme.json" \
        '.customThemeFile == $theme and .showDock == false and (.barConfigs | length == 1)' \
        "$processed_settings" >/dev/null; then
        log_error "Merged DMS settings do not have the expected theme, single bar, and hidden dock"
        rm -f -- "$temp_settings" "$processed_settings"
        return 1
    fi
    if jq -e '(.desktopClockEnabled == true) or (.systemMonitorEnabled == true) or
        ([.desktopWidgetInstances[]? | select(.enabled != false)] | length > 0)' \
        "$processed_settings" >/dev/null; then
        log_error "Merged DMS settings must not enable desktop widgets"
        rm -f -- "$temp_settings" "$processed_settings"
        return 1
    fi

    if [ -e "$dms_dir/settings.json" ] || [ -L "$dms_dir/settings.json" ]; then
        backup="$dms_dir/settings.json.backup-$(date +%Y%m%d_%H%M%S)"
        if [ -e "$backup" ] || [ -L "$backup" ]; then
            log_error "DMS settings backup already exists: $backup"
            rm -f -- "$temp_settings" "$processed_settings"
            return 1
        fi
        if ! mv -- "$dms_dir/settings.json" "$backup"; then
            log_error "Could not back up existing DMS settings"
            rm -f -- "$temp_settings" "$processed_settings"
            return 1
        fi
        log_warn "Existing DMS settings backed up to: $backup"
    fi

    if ! mv -- "$processed_settings" "$dms_dir/settings.json"; then
        log_error "Could not install merged DMS settings"
        if [ -n "$backup" ] && { [ -e "$backup" ] || [ -L "$backup" ]; }; then
            if ! mv -- "$backup" "$dms_dir/settings.json"; then
                log_error "Could not restore the previous DMS settings from $backup"
            fi
        fi
        rm -f -- "$temp_settings" "$processed_settings"
        return 1
    fi
    rm -f -- "$temp_settings"

    local css_file
    for css_file in "$repo_dir/configs/shared/DankMaterialShell"/*.css "$repo_dir/configs/$compositor/DankMaterialShell"/*.css; do
        [ -f "$css_file" ] || continue
        if ! cp -- "$css_file" "$dms_dir/"; then
            log_error "Could not deploy DMS stylesheet: $css_file"
            return 1
        fi
    done

    archive_legacy_dms_config "$config_dir" || return 1

    log_success "DMS configurations merged"
}

# Main deployment function
deploy_configurations() {
    local repo_dir="$1"
    local install_hyprland="$2"
    local install_niri="$3"

    log_step "Deploying Configurations"

    # Deploy assets first
    deploy_assets "$repo_dir" || return 1

    # Always deploy shared configs
    deploy_shared_configs "$repo_dir" || return 1
    create_symlink "$repo_dir/scripts/start-niri-desktop.sh" \
        "$(get_user_home)/.local/bin/arch-dots-start-niri-desktop" || return 1
    enable_user_audio || return 1
    deploy_update_notifier "$repo_dir" || return 1

    # Deploy compositor-specific configs
    if [ "$install_hyprland" = "true" ]; then
        deploy_hyprland_configs "$repo_dir" || return 1
        merge_dms_configs "$repo_dir" "hyprland" || return 1
    fi

    if [ "$install_niri" = "true" ]; then
        deploy_niri_configs "$repo_dir" || return 1
        merge_dms_configs "$repo_dir" "niri" || return 1
    fi

    log_success "All configurations deployed successfully"
}
