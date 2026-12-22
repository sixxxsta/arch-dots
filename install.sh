#!/usr/bin/env bash
# DonArch Installer
# Don's Arch Configurations for Hyprland & Niri with DankMaterialShell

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
source "$REPO_DIR/lib/dcli.sh"

# Installation state variables
INSTALL_HYPRLAND=false
INSTALL_NIRI=false
INSTALL_DCLI=false
SELECTED_SHELL="dms"  # Default to DMS
OPTIONAL_APPS=()
DRY_RUN=false
DEFAULTS_MODE=false
CREATE_CONFIG_BACKUP=false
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
    • Desktop Shell - DMS (recommended) or Noctalia
  • Catppuccin Mocha theme across all applications
  • Zsh and a minimal Neovim configuration
  • Automatic AMD, Intel, and NVIDIA graphics support
  • CPU microcode for Intel and AMD processors

The installer will:
  1. Check your system requirements
  2. Fully update the system before installing packages
  3. Detect hardware and select matching graphics drivers and CPU microcode
  4. Install the Niri compositor and selected desktop shell
  5. Install required packages and optional applications
  6. Install the greetd/regreet login screen
  7. Deploy configuration files (via symlinks)
  8. Apply themes and set up the display manager

Existing config targets are backed up before replacement; a full ~/.config backup is optional.

EOF

    if [ "$DRY_RUN" = true ]; then
        log_info "Dry-run mode: no packages, files, or services will be changed"
        return
    fi

    if [ "$DEFAULTS_MODE" = true ]; then
        log_info "Defaults mode: recommended choices will be applied without optional apps or dcli"
        return
    fi

    if ! prompt_yes_no "Do you want to continue?" "y"; then
        echo ""
        log_info "Installation cancelled"
        exit 0
    fi
}

# User selection menu for compositors
select_compositors() {
    log_step "Compositor Selection"

    # Hyprland temporarily disabled - only Niri available
    log_info "Hyprland configuration is currently being reworked."
    log_info "Only Niri is available for installation at this time."
    echo ""

    INSTALL_HYPRLAND=false
    INSTALL_NIRI=true

    log_info "Selected compositor: Niri"
    echo ""
}

# User selection menu for shell (dms or noctalia)
select_shell() {
    log_step "Desktop Shell Selection"

    if [ "$DEFAULTS_MODE" = true ]; then
        SELECTED_SHELL="dms"
        log_info "Defaults mode selected Dank Material Shell (DMS)"
        return
    fi

    echo "Which desktop shell would you like to use?"
    echo ""
    echo "1) Dank Material Shell (DMS) (Recommended) - Feature-rich"
    echo "2) Noctalia Shell - Legacy compatibility"
    echo ""

    local choice
    while true; do
        read -p "Enter your choice (1-2) [default: 1]: " choice
        # Default to 1 if empty
        choice=${choice:-1}
        case $choice in
            1)
                SELECTED_SHELL="dms"
                break
                ;;
            2)
                SELECTED_SHELL="noctalia"
                break
                ;;
            *)
                log_error "Invalid choice. Please enter 1 or 2."
                ;;
        esac
    done

    echo ""
    if [ "$SELECTED_SHELL" = "dms" ]; then
        log_info "Selected shell: Dank Material Shell (DMS)"
    else
        log_info "Selected shell: Noctalia Shell"
    fi
    echo ""
}

# User selection menu for optional apps
select_optional_apps() {
    log_step "Optional Applications"

    if [ "$DEFAULTS_MODE" = true ]; then
        OPTIONAL_APPS=()
        log_info "Defaults mode skips optional applications"
        return
    fi

    echo "Select optional applications to install (enter numbers separated by spaces, or press Enter to skip):"
    echo ""
    echo "1) Zen Browser (privacy-focused browser)"
    echo "2) Zed (modern code editor)"
    echo "3) Helix (modal text editor)"
    echo ""

    read -p "Enter your choices (e.g., '1 3' or just Enter to skip): " choices

    # Parse selections
    for choice in $choices; do
        case $choice in
            1) OPTIONAL_APPS+=("zen-browser-bin") ;;
            2) OPTIONAL_APPS+=("zed") ;;
            3) OPTIONAL_APPS+=("helix") ;;
            *) log_warn "Invalid choice '$choice' ignored" ;;
        esac
    done

    echo ""
    if [ ${#OPTIONAL_APPS[@]} -gt 0 ]; then
        log_info "Selected optional applications:"
        for app in "${OPTIONAL_APPS[@]}"; do
            echo "  • $app"
        done
    else
        log_info "No optional applications selected"
    fi
    echo ""
}

# Ask user if they want dcli integration
select_dcli() {
    if [ "$DEFAULTS_MODE" = true ]; then
        INSTALL_DCLI=false
        log_info "Defaults mode skips optional dcli integration"
        return
    fi

    clear
    if prompt_dcli_installation; then
        INSTALL_DCLI=true
        log_info "dcli will be installed and configured"
    else
        INSTALL_DCLI=false
        log_info "Skipping dcli installation"
    fi
    echo ""
}

# Backup confirmation
confirm_backup() {
    log_step "Configuration Backup"

    if [ "$DEFAULTS_MODE" = true ]; then
        CREATE_CONFIG_BACKUP=false
        log_info "Defaults mode skips the full ~/.config backup; individual existing targets are still preserved"
        return
    fi

    log_info "Choose a full ~/.config backup; existing config targets are also preserved individually"
    echo ""

    if prompt_yes_no "Create backup of existing configurations?" "y"; then
        CREATE_CONFIG_BACKUP=true
        if [ "$DRY_RUN" = true ]; then
            log_info "Dry-run: would create a full ~/.config backup"
        elif ! backup_existing_configs; then
            log_warn "Full backup could not be created; individual config targets will still be preserved"
        fi
    else
        log_info "Skipping the full backup; existing config targets will still be backed up individually"
    fi
    echo ""
}

print_package_list() {
    local package_file="$1"
    local description="$2"
    local package

    [ -f "$package_file" ] || return 0
    echo ""
    echo "  $description:"
    while IFS= read -r package || [ -n "$package" ]; do
        [[ -z "$package" || "$package" =~ ^# ]] && continue
        echo "    - $package"
    done < "$package_file"
}

show_install_plan() {
    log_step "Installation Preview (No Changes Applied)"
    echo "System actions:"
    echo "  - Full system upgrade before package installation"
    echo "  - Configure greetd/regreet and Niri session before enabling the login manager"
    echo "  - Verify the NVIDIA kernel module; attempt a DKMS rebuild if it is missing"
    echo "  - Enable PipeWire user audio services"
    if [ "$CREATE_CONFIG_BACKUP" = true ]; then
        echo "  - Back up ~/.config"
    fi
    echo "  - Preserve any existing config target before replacing it with a symlink"
    echo "  - Deploy Niri, Zsh, Neovim, Kitty, and theme configuration under ~/.config"
    echo "  - Link the Zsh startup file to ~/.zshrc"
    if [ "$DEFAULTS_MODE" = true ]; then
        echo "  - Set Zsh as the login shell"
    else
        echo "  - Offer to set Zsh as the login shell (requires your confirmation)"
    fi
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

    if [ "$SELECTED_SHELL" = "dms" ]; then
        echo ""
        echo "  Desktop shell: quickshell, dms-shell-git (AUR)"
        echo "  Conflicts removed if installed: noctalia-shell, noctalia-qs"
    else
        echo ""
        echo "  Desktop shell: noctalia-shell (AUR)"
        echo "  Conflicts removed if installed: dms-shell-git, quickshell"
    fi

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

    if [ "${#OPTIONAL_APPS[@]}" -gt 0 ]; then
        echo ""
        echo "  Optional applications:"
        printf '    - %s\n' "${OPTIONAL_APPS[@]}"
    fi

    if [ "$INSTALL_DCLI" = true ]; then
        echo ""
        echo "  dcli integration: enabled"
    fi
    echo ""
    if [ "$DEFAULTS_MODE" = true ]; then
        log_info "Run 'bash install.sh --defaults' to apply this plan"
    else
        log_info "Run 'bash install.sh' to apply this plan"
    fi
}

# Validate Niri configuration after deployment
validate_niri_configuration() {
    local user_home
    user_home="$(get_user_home)"
    local niri_config="$user_home/.config/niri/config.kdl"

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
    return 0
}

# Post-installation steps
post_install() {
    log_step "Post-Installation"

    # Keep interactive installs opt-in; defaults mode follows the documented Zsh setup.
    if command_exists zsh; then
        echo ""
        if [ "$DEFAULTS_MODE" = true ]; then
            sudo chsh -s "$(command -v zsh)" "$(detect_user)"
            log_success "Default shell set to Zsh"
        elif prompt_yes_no "Set Zsh as your default shell?" "y"; then
            sudo chsh -s "$(command -v zsh)" "$(detect_user)"
            log_success "Default shell set to Zsh"
        fi
    fi

    echo ""
    print_separator
    echo ""
    log_success "Installation Complete!"
    echo ""
    echo -e "${CYAN}Next Steps:${NC}"
    echo "  1. Reboot your system to activate the display manager"
    echo "  2. At the login screen, select your preferred session:"
    [ "$INSTALL_HYPRLAND" = true ] && echo "     • Hyprland"
    [ "$INSTALL_NIRI" = true ] && echo "     • Niri"
    echo "  3. Log in and enjoy your beautiful desktop!"
    echo "  4. After logging in, run 'bash scripts/doctor.sh' from this repository"
    echo ""
    echo -e "${CYAN}Key Bindings:${NC}"
    if [ "$SELECTED_SHELL" = "dms" ]; then
        echo "  • Super+Space    - Application launcher (DMS)"
    else
        echo "  • Super+Space    - Application launcher (Noctalia)"
    fi
    echo "  • Super+T        - Terminal (kitty)"
    echo "  • Super+Q        - Close window"
    echo "  • Super+F        - File manager (nemo)"
    echo ""
    echo -e "${CYAN}Configuration Files:${NC}"
    echo "  All configs are symlinked from: $REPO_DIR/configs/"
    echo "  Edit files in the repo and changes will apply immediately"
    echo ""

    if [ "$INSTALL_DCLI" = true ]; then
        echo -e "${CYAN}dcli Configuration:${NC}"
        echo "  dcli config location: ~/.config/arch-config"
        echo "  Run 'dcli status' to view your configuration"
        echo "  Run 'dcli repo init' to set up git tracking (recommended)"
        echo ""
    fi

    echo -e "${YELLOW}Tip:${NC} Keep this repository to update configs and run update!"
    echo ""
    print_separator
    echo ""

    if [ "$DEFAULTS_MODE" = true ]; then
        log_info "Defaults mode does not reboot automatically; reboot when you are ready"
    elif prompt_yes_no "Reboot now?" "n"; then
        log_info "Rebooting..."
        sleep 2
        sudo reboot
    else
        log_info "Remember to reboot before using the new desktop environment"
    fi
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
        else
            log_warn "No AUR helper found; package preview is still available"
        fi
        export AUR_HELPER
    else
        run_all_checks || die "System checks failed"
    fi

    detect_hardware "$REPO_DIR" || die "Hardware could not be identified safely"

    # User selections
    select_compositors
    select_shell
    select_optional_apps
    select_dcli

    # Confirm backup
    confirm_backup

    if [ "$DRY_RUN" = true ]; then
        show_install_plan
        return 0
    fi

    # Arch Linux only supports full system upgrades; avoid partial upgrades.
    update_system || die "System update failed; packages were not installed"

    # Install packages
    install_core_packages "$REPO_DIR" || die "Failed to install core packages"
    install_compositor_packages "$REPO_DIR" "$INSTALL_HYPRLAND" "$INSTALL_NIRI" || die "Failed to install compositor packages"
    install_theme_packages "$REPO_DIR" || die "Failed to install theme packages"
    install_login_packages "$REPO_DIR" || die "Failed to install login manager packages"
    
    install_hardware_support || die "Failed to install detected hardware support"
    
    install_shell_packages "$REPO_DIR" "$SELECTED_SHELL" || die "Failed to install shell packages"
    install_required_apps "$REPO_DIR" || die "Failed to install required applications"

    if [ ${#OPTIONAL_APPS[@]} -gt 0 ]; then
        install_optional_apps "$REPO_DIR" "${OPTIONAL_APPS[@]}"
    fi

    # Deploy configurations
    deploy_configurations "$REPO_DIR" "$INSTALL_HYPRLAND" "$INSTALL_NIRI" "$SELECTED_SHELL" || die "Failed to deploy configurations"

    # Validate compositor configuration
    validate_niri_configuration || die "Failed to validate Niri configuration"

    # Apply themes
    apply_themes "$REPO_DIR" "$INSTALL_HYPRLAND" "$INSTALL_NIRI" || die "Failed to apply themes"

    # Setup greeter
    setup_greeter "$INSTALL_HYPRLAND" "$INSTALL_NIRI" "$SELECTED_SHELL" || die "Failed to setup greeter"

    # Setup dcli if selected
    if [ "$INSTALL_DCLI" = true ]; then
        setup_dcli "$(detect_user)" "$REPO_DIR" "$INSTALL_HYPRLAND" "$INSTALL_NIRI" "$SELECTED_SHELL" "${OPTIONAL_APPS[@]}" || log_warn "dcli setup failed, but continuing with installation"
    fi

    # Post-installation
    post_install
}

# Run main installation
parse_arguments "$@"
main
