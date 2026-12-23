#!/usr/bin/env bash
# DonArch Installer
# Arch Dots fixed Niri and DankMaterialShell profile

set -euo pipefail

# Get repository directory
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Source library functions
source "$REPO_DIR/lib/utils.sh"
source "$REPO_DIR/lib/checks.sh"
source "$REPO_DIR/lib/packages.sh"
source "$REPO_DIR/lib/hardware.sh"
source "$REPO_DIR/lib/dotfiles.sh"
source "$REPO_DIR/lib/themes.sh"
source "$REPO_DIR/lib/greeter.sh"

# Installation state variables
INSTALL_HYPRLAND=false
INSTALL_NIRI=true
DRY_RUN=false
DEFAULTS_MODE=false
AUR_HELPER=""

usage() {
    echo "Usage: bash install.sh [--dry-run] [--defaults] [--help]"
}

parse_arguments() {
    for arg in "$@"; do
        case "$arg" in
            --dry-run)
                DRY_RUN=true
                ;;
            --defaults)
                DEFAULTS_MODE=true
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                usage >&2
                log_error "Unknown option: $arg"
                exit 2
                ;;
        esac
    done
}

# Display welcome screen
show_welcome() {
    print_banner

    cat << 'EOF'
This installer will set up Beautiful Dots configurations for:
  • Niri - Scrollable-tiling Wayland compositor
  • DankMaterialShell (DMS) desktop shell
  • Zen Browser
  • Catppuccin Mocha theme across supported applications
  • Zsh and a minimal Neovim configuration
  • Automatic AMD, Intel, and NVIDIA graphics support
  • CPU microcode for Intel and AMD processors

The installer will:
  1. Check your system requirements
  2. Fully update the system before installing packages
  3. Detect hardware and select matching graphics drivers and CPU microcode
  4. Install Niri, DMS, and the fixed application set
  5. Install the DMS login screen with matching wallpaper and theme
  6. Deploy configuration files (via symlinks)
  7. Apply themes, wallpapers, and set up the display manager

Existing configuration targets are backed up before replacement.

EOF

    if [ "$DRY_RUN" = true ]; then
        log_info "Dry-run mode: no packages, files, or services will be changed"
        return
    fi

    if [ "$DEFAULTS_MODE" = true ]; then
        log_info "Fixed Niri + DMS profile selected; confirmation skipped"
        return
    fi

    if ! prompt_yes_no "Do you want to continue?" "y"; then
        echo ""
        log_info "Installation cancelled"
        exit 0
    fi
}

print_package_list() {
    local package_file="$1"
    local description="$2"
    local package

    [ -f "$package_file" ] || return 0
    echo ""
    echo "  $description:"
    while IFS= read -r package || [ -n "$package" ]; do
        package="${package%$'\r'}"
        [[ -z "$package" || "$package" =~ ^# ]] && continue
        echo "    - $package"
    done < "$package_file"
}

show_install_plan() {
    log_step "Installation Preview (No Changes Applied)"
    echo "System actions:"
    echo "  - Full system upgrade before package installation"
    echo "  - Configure greetd with DMS Greeter and the Niri session"
    echo "  - Verify the NVIDIA kernel module; attempt a DKMS rebuild if it is missing"
    echo "  - Enable PipeWire user audio services"
    echo "  - Verify Niri, DMS, the Catppuccin theme, and wallpaper startup"
    echo "  - Preserve any existing config target before replacing it with a symlink"
    echo "  - Deploy Niri, Zsh, Neovim, Kitty, and theme configuration under ~/.config"
    echo "  - Link the Zsh startup file to ~/.zshrc"
    echo "  - Set Zsh as the login shell"
    echo "  - Apply GTK theme settings and write GTK2/cursor configuration"
    echo "  - Add the update checker to ~/.local/bin and a user systemd timer"
    echo "  - Configure a daily update check (notifications only; no packages are installed)"
    echo ""
    echo "Packages to install:"
    print_package_list "$REPO_DIR/packages/core.txt" "Core"
    print_package_list "$REPO_DIR/packages/niri.txt" "Niri"
    print_package_list "$REPO_DIR/packages/themes.txt" "Themes"
    print_package_list "$REPO_DIR/packages/login.txt" "Login manager"
    print_package_list "$REPO_DIR/packages/apps-required.txt" "Required applications"

    echo ""
    print_package_list "$REPO_DIR/packages/dms.txt" "Desktop shell"

    if [ -n "$CPU_MICROCODE_PACKAGE" ]; then
        echo ""
        echo "  CPU microcode: $CPU_MICROCODE_PACKAGE"
    fi

    local package_file
    for package_file in "${HARDWARE_GPU_PACKAGE_FILES[@]}"; do
        case "${package_file##*/}" in
            gpu-amd.txt) print_package_list "$package_file" "AMD graphics support" ;;
            gpu-intel.txt) print_package_list "$package_file" "Intel graphics support" ;;
        esac
    done

    if [ -n "$NVIDIA_DRIVER_PACKAGE_FILE" ]; then
        print_package_list "$NVIDIA_DRIVER_PACKAGE_FILE" "NVIDIA $NVIDIA_DRIVER_KIND driver"
        echo "  Kernel headers: ${NVIDIA_HEADERS[*]}"
    fi

    echo ""
    log_info "Run 'bash install.sh --defaults' to skip the installer's initial confirmation"
}

# Validate Niri configuration after deployment
validate_niri_configuration() {
    local user_home
    user_home="$(get_user_home)"
    local niri_config="$user_home/.config/niri/config.kdl"
    local dms_settings="$user_home/.config/dms/settings.json"
    local dms_theme="$user_home/.config/dms/themes/catppuccin/theme.json"
    local dms_startup="$user_home/.config/niri/dms/startup.kdl"
    local wallpaper="$user_home/.config/donarch/assets/wallpapers/main-wallpaper.jpg"
    local desktop_launcher="$user_home/.local/bin/arch-dots-start-niri-desktop"

    if [ "$INSTALL_NIRI" != true ]; then
        return 0
    fi

    if ! command_exists niri; then
        log_error "niri command not found; cannot validate the deployed config"
        return 1
    fi

    if [ ! -f "$niri_config" ]; then
        log_error "Niri config not found at $niri_config"
        return 1
    fi

    log_info "Validating Niri configuration..."
    if ! niri validate; then
        log_error "Niri configuration is invalid"
        return 1
    fi

    log_success "Niri configuration is valid"

    if ! command_exists dms; then
        log_error "DMS command not found after installing the fixed desktop profile"
        return 1
    fi

    if [ ! -f "$desktop_launcher" ] || [ ! -f "$wallpaper" ]; then
        log_error "Niri desktop startup or the default wallpaper is missing"
        return 1
    fi
    if ! grep -Fq 'arch-dots-start-niri-desktop' "$dms_startup" ||
        ! grep -Fq 'pkill -x waybar' "$desktop_launcher" ||
        ! grep -Fq 'dms ipc call wallpaper set' "$desktop_launcher"; then
        log_error "Niri does not have the expected DMS or wallpaper startup commands"
        return 1
    fi

    if ! command_exists jq || [ ! -f "$dms_settings" ] || [ ! -f "$dms_theme" ]; then
        log_error "DMS settings or the Catppuccin theme were not deployed"
        return 1
    fi

    if ! jq -e --arg theme "$dms_theme" \
        '.customThemeFile == $theme and .showDock == false and (.barConfigs | length == 1) and .barConfigs[0].screenPreferences == ["all"]' \
        "$dms_settings" >/dev/null; then
        log_error "DMS settings are invalid or do not use the fixed universal theme, single bar, and hidden dock"
        return 1
    fi
    if jq -e '(.desktopClockEnabled == true) or (.systemMonitorEnabled == true) or
        ([.desktopWidgetInstances[]? | select(.enabled != false)] | length > 0)' \
        "$dms_settings" >/dev/null; then
        log_error "DMS desktop widgets are enabled; the default profile must leave the desktop center empty"
        return 1
    fi
    if ! jq -e . "$dms_theme" >/dev/null; then
        log_error "The deployed Catppuccin DMS theme is not valid JSON"
        return 1
    fi

    log_success "DMS theme, single universal bar, hidden dock, empty desktop, and wallpaper startup are ready"
    return 0
}

# Post-installation steps
post_install() {
    log_step "Post-Installation"

    if ! command_exists zsh; then
        log_error "Zsh is missing after installing the fixed application set"
        return 1
    fi

    local user
    local current_shell
    user="$(detect_user)"
    current_shell="$(getent passwd "$user" | cut -d: -f7)"
    if [ "$current_shell" != "$(command -v zsh)" ]; then
        sudo chsh -s "$(command -v zsh)" "$user"
        log_success "Default shell set to Zsh"
    else
        log_info "Zsh is already the default shell"
    fi

    echo ""
    print_separator
    echo ""
    log_success "Installation Complete!"
    echo ""
    echo -e "${CYAN}Next Steps:${NC}"
    echo "  1. Reboot your system to activate the display manager"
    echo "  2. Log in to the Niri session"
    echo "  3. After logging in, run 'bash scripts/doctor.sh' from this repository"
    echo ""
    echo -e "${CYAN}Key Bindings:${NC}"
    echo "  • Super+Space    - Application launcher (DMS)"
    echo "  • Super+T        - Terminal (kitty)"
    echo "  • Super+Q        - Close window"
    echo "  • Super+F        - File manager (nemo)"
    echo ""
    echo -e "${CYAN}Configuration Files:${NC}"
    echo "  All configs are symlinked from: $REPO_DIR/configs/"
    echo "  Edit files in the repo and changes will apply immediately"
    echo ""

    echo -e "${YELLOW}Tip:${NC} Keep this repository to update configs and run update!"
    echo ""
    print_separator
    echo ""

    log_info "Reboot when you are ready to start the new desktop session"
}

# Main installation flow
main() {
    # Welcome screen
    show_welcome

    if [ "$DRY_RUN" = true ]; then
        check_not_root || die "System checks failed"
        check_arch_based || die "System checks failed"
        if command_exists paru; then
            AUR_HELPER=paru
        elif command_exists yay; then
            AUR_HELPER=yay
        elif command_exists pikaur; then
            AUR_HELPER=pikaur
        elif command_exists pakku; then
            AUR_HELPER=pakku
        else
            log_warn "No AUR helper found; package preview is still available"
        fi
        export AUR_HELPER
    else
        run_all_checks || die "System checks failed"
    fi

    log_info "Fixed profile: Niri + DMS + Zen Browser"

    if [ "$DRY_RUN" = true ]; then
        detect_hardware "$REPO_DIR" || die "Hardware could not be identified safely"
        show_install_plan
        return 0
    fi

    # Arch Linux only supports full system upgrades; avoid partial upgrades.
    update_system || die "System update failed; packages were not installed"

    # Install packages
    install_core_packages "$REPO_DIR" || die "Failed to install core packages"
    detect_hardware "$REPO_DIR" || die "Hardware could not be identified safely"
    install_compositor_packages "$REPO_DIR" "$INSTALL_HYPRLAND" "$INSTALL_NIRI" || die "Failed to install compositor packages"
    install_theme_packages "$REPO_DIR" || die "Failed to install theme packages"
    install_login_packages "$REPO_DIR" || die "Failed to install login manager packages"
    
    install_hardware_support || die "Failed to install detected hardware support"
    
    install_dms_packages "$REPO_DIR" || die "Failed to install DMS"
    install_required_apps "$REPO_DIR" || die "Failed to install required applications"

    # Deploy configurations
    deploy_configurations "$REPO_DIR" "$INSTALL_HYPRLAND" "$INSTALL_NIRI" || die "Failed to deploy configurations"

    # Validate compositor configuration
    validate_niri_configuration || die "Failed to validate Niri configuration"

    # Apply themes
    apply_themes "$REPO_DIR" "$INSTALL_HYPRLAND" "$INSTALL_NIRI" || die "Failed to apply themes"

    # Setup greeter
    setup_greeter "$REPO_DIR" || die "Failed to setup greetd"

    # Post-installation
    post_install
}

# Run main installation
parse_arguments "$@"
main
