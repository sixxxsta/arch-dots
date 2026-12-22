#!/usr/bin/env bash
# Update Arch Linux packages and safely prune old pacman cache files.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/utils.sh"
source "$SCRIPT_DIR/lib/packages.sh"

usage() {
    echo "Usage: bash update.sh [--no-cache-clean]"
}

clean_cache=true
for arg in "$@"; do
    case "$arg" in
        --no-cache-clean)
            clean_cache=false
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

if [ "$EUID" -eq 0 ]; then
    log_error "Run this script as a normal user; sudo will be used when needed"
    exit 1
fi

if command_exists paru; then
    AUR_HELPER=paru
elif command_exists yay; then
    AUR_HELPER=yay
else
    AUR_HELPER=""
    log_warn "No AUR helper found; updating official packages only"
fi

update_system || exit 1

if [ "$clean_cache" = false ]; then
    log_info "Skipping package cache cleanup"
    exit 0
fi

if ! command_exists paccache; then
    log_info "Installing pacman-contrib for safe package cache cleanup..."
    if ! sudo pacman -S --needed pacman-contrib; then
        log_error "Could not install pacman-contrib; cache was not cleaned"
        exit 1
    fi
fi

if ! command_exists paccache; then
    log_error "paccache is still unavailable after installing pacman-contrib"
    exit 1
fi

log_step "Cleaning Package Cache"
sudo paccache -rk3
sudo paccache -ruk0
log_success "Old versions and cached packages that are no longer installed were removed"
