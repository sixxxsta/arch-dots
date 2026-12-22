#!/usr/bin/env bash
set -u

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
GPU_INFO=""
GPU_DEVICES=""
GPU_VENDORS=()

usage() {
    printf 'Usage: doctor\n\nRead-only checks for Arch Dots hardware, boot, network, audio, and Wayland setup.\n'
}

report() {
    local level="$1"
    shift
    printf '[%s] %s\n' "$level" "$*"

    case "$level" in
        PASS) PASS_COUNT=$((PASS_COUNT + 1)) ;;
        WARN) WARN_COUNT=$((WARN_COUNT + 1)) ;;
        FAIL) FAIL_COUNT=$((FAIL_COUNT + 1)) ;;
        SKIP) SKIP_COUNT=$((SKIP_COUNT + 1)) ;;
    esac
}

package_installed() {
    pacman -Q "$1" >/dev/null 2>&1
}

check_packages() {
    local label="$1"
    shift
    local missing=()
    local package

    for package in "$@"; do
        if ! package_installed "$package"; then
            missing+=("$package")
        fi
    done

    if (( ${#missing[@]} == 0 )); then
        report PASS "$label packages are installed"
    else
        report FAIL "$label packages are missing: ${missing[*]}"
    fi
}

system_service_active() {
    systemctl is-active --quiet "$1" >/dev/null 2>&1
}

user_service_active() {
    systemctl --user is-active --quiet "$1" >/dev/null 2>&1
}

check_kernel_and_microcode() {
    local kernel_release
    local cpu_vendor
    local microcode_package=""
    local microcode_revision

    kernel_release="$(uname -r)"
    if [[ -d "/usr/lib/modules/$kernel_release" ]]; then
        report PASS "Running kernel $kernel_release has a modules directory"
    else
        report FAIL "No modules directory found for running kernel $kernel_release"
    fi

    cpu_vendor="$(awk -F: '/^vendor_id[[:space:]]*:/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' /proc/cpuinfo 2>/dev/null)"
    case "$cpu_vendor" in
        GenuineIntel) microcode_package="intel-ucode" ;;
        AuthenticAMD) microcode_package="amd-ucode" ;;
        "")
            report WARN "Could not identify the CPU vendor; microcode status is unknown"
            ;;
        *)
            report SKIP "No automatic microcode check for CPU vendor $cpu_vendor"
            ;;
    esac

    if [[ -n "$microcode_package" ]]; then
        if package_installed "$microcode_package"; then
            report PASS "$microcode_package is installed"
        else
            report FAIL "$microcode_package is missing"
        fi

        microcode_revision="$(awk -F: '/^microcode[[:space:]]*:/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' /proc/cpuinfo 2>/dev/null)"
        if [[ -n "$microcode_revision" &&
              "$microcode_revision" != "0x0" &&
              "$microcode_revision" != "0xffffffff" ]]; then
            report PASS "CPU reports microcode revision $microcode_revision"
        else
            report WARN "No active CPU microcode revision was reported; verify it after a reboot"
        fi
    fi
}

detect_gpu_devices() {
    local vendor

    if ! command -v lspci >/dev/null 2>&1; then
        report WARN "lspci is unavailable; install pciutils to inspect graphics devices"
        return
    fi

    if ! GPU_INFO="$(lspci -nnk 2>/dev/null)"; then
        report WARN "Could not read PCI device and kernel-driver information"
        return
    fi

    GPU_DEVICES="$(printf '%s\n' "$GPU_INFO" | grep -E 'VGA compatible controller|3D controller|Display controller' || true)"
    if [[ -z "$GPU_DEVICES" ]]; then
        report WARN "No PCI display controller was detected"
        return
    fi

    for vendor in 1002 8086 10de; do
        if printf '%s\n' "$GPU_DEVICES" | grep -Fq "[$vendor:"; then
            GPU_VENDORS+=("$vendor")
        fi
    done

    local counts
    counts="$(printf '%s\n' "$GPU_INFO" | awk '
        /VGA compatible controller|3D controller|Display controller/ {
            if (in_gpu && !bound) unbound++
            devices++
            in_gpu = 1
            bound = 0
            next
        }
        /^[^[:space:]]/ {
            if (in_gpu && !bound) unbound++
            in_gpu = 0
        }
        in_gpu && /Kernel driver in use:/ { bound = 1 }
        END {
            if (in_gpu && !bound) unbound++
            printf "%d %d\n", devices, unbound
        }
    ')"
    local device_count unbound_count
    read -r device_count unbound_count <<< "$counts"

    if (( device_count == 0 )); then
        report WARN "No PCI display controller was detected"
    elif (( unbound_count > 0 )); then
        report FAIL "$unbound_count of $device_count display controller(s) have no active kernel driver"
    else
        report PASS "All $device_count detected display controller(s) have an active kernel driver"
    fi

    if [[ " ${GPU_VENDORS[*]} " == *" 1002 "* ]]; then
        check_packages "AMD graphics" vulkan-radeon linux-firmware-amdgpu
    fi
    if [[ " ${GPU_VENDORS[*]} " == *" 8086 "* ]]; then
        check_packages "Intel graphics" vulkan-intel linux-firmware-intel
    fi
    if [[ " ${GPU_VENDORS[*]} " == *" 10de "* ]]; then
        check_packages "NVIDIA graphics" nvidia-utils
        if ! package_installed nvidia-open-dkms && ! package_installed nvidia-dkms; then
            report FAIL "Neither nvidia-open-dkms nor nvidia-dkms is installed"
        else
            report PASS "An NVIDIA DKMS kernel module package is installed"
        fi

        local nvidia_driver_count
        nvidia_driver_count="$(printf '%s\n' "$GPU_INFO" | awk '
            /VGA compatible controller|3D controller|Display controller/ {
                in_nvidia = ($0 ~ /\[10de:/)
                next
            }
            /^[^[:space:]]/ { in_nvidia = 0 }
            in_nvidia && /Kernel driver in use:[[:space:]]*nvidia([[:space:]]|$)/ { count++ }
            END { print count + 0 }
        ')"
        if (( nvidia_driver_count > 0 )); then
            report PASS "The NVIDIA kernel driver is bound to a detected GPU"
        else
            report FAIL "NVIDIA GPU is not using the nvidia kernel driver"
        fi

        local pkgbase_file
        local kernel_base
        local metadata_found=false
        local missing_headers=()
        for pkgbase_file in /usr/lib/modules/*/pkgbase; do
            [[ -r "$pkgbase_file" ]] || continue
            IFS= read -r kernel_base < "$pkgbase_file" || continue
            [[ -n "$kernel_base" ]] || continue
            metadata_found=true
            if ! package_installed "${kernel_base}-headers"; then
                missing_headers+=("${kernel_base}-headers")
            fi
        done

        if [[ "$metadata_found" != true ]]; then
            report WARN "Could not identify installed kernel pkgbase metadata for NVIDIA headers"
        elif (( ${#missing_headers[@]} == 0 )); then
            report PASS "Headers are installed for all detected kernel pkgbases"
        else
            report WARN "NVIDIA DKMS headers are missing: ${missing_headers[*]}"
        fi
    fi
}

check_vulkan_acceleration() {
    local vulkan_output

    if ! command -v vulkaninfo >/dev/null 2>&1; then
        report SKIP "vulkaninfo is unavailable; install vulkan-tools to test Vulkan device detection"
        return
    fi

    if ! vulkan_output="$(vulkaninfo --summary 2>&1)"; then
        report FAIL "vulkaninfo could not initialize a Vulkan device: ${vulkan_output##*$'\n'}"
        return
    fi

    if printf '%s\n' "$vulkan_output" | grep -Eiq 'llvmpipe|lavapipe|software rasterizer'; then
        report WARN "Vulkan is using a software renderer; check the installed GPU driver"
    elif printf '%s\n' "$vulkan_output" | grep -Eiq 'GPU[0-9]+:|deviceName[[:space:]]*='; then
        report PASS "Vulkan detected a graphics device"
    else
        report WARN "Vulkan initialized, but no graphics device was identified in its summary"
    fi
}

check_network() {
    local active_service=""
    local service

    for service in NetworkManager.service systemd-networkd.service; do
        if system_service_active "$service"; then
            active_service="$service"
            break
        fi
    done

    if [[ -n "$active_service" ]]; then
        report PASS "$active_service is active"
    else
        report WARN "Neither NetworkManager nor systemd-networkd is active"
    fi

    if command -v ip >/dev/null 2>&1 && ip route show default 2>/dev/null | grep -q .; then
        report PASS "A default network route is configured"
    else
        report WARN "No default network route was found"
    fi
}

check_audio() {
    local user_manager_available=true
    local service
    local missing=()

    if ! systemctl --user show-environment >/dev/null 2>&1; then
        user_manager_available=false
    fi

    if [[ "$user_manager_available" != true ]]; then
        report SKIP "No user systemd session; run doctor from your logged-in desktop"
        return
    fi

    for service in pipewire.service pipewire-pulse.service wireplumber.service; do
        if ! user_service_active "$service"; then
            missing+=("$service")
        fi
    done

    if (( ${#missing[@]} == 0 )); then
        report PASS "PipeWire, PulseAudio compatibility, and WirePlumber services are active"
    else
        report WARN "Audio services are not all active: ${missing[*]}"
    fi

    if command -v wpctl >/dev/null 2>&1; then
        if wpctl get-volume @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1; then
            report PASS "A default audio output is available"
        else
            report WARN "No default audio output is available; check connected devices and audio settings"
        fi
    else
        report SKIP "wpctl is unavailable; install wireplumber to inspect audio devices"
    fi
}

check_wayland_portals() {
    check_packages "Wayland portal" xdg-desktop-portal xdg-desktop-portal-gnome

    if [[ "${XDG_SESSION_TYPE:-}" == wayland && -n "${WAYLAND_DISPLAY:-}" ]]; then
        report PASS "Running inside a Wayland session (${XDG_CURRENT_DESKTOP:-desktop})"
        if command -v busctl >/dev/null 2>&1 &&
            busctl --user --no-pager list 2>/dev/null |
                grep -Eq '^[[:space:]]*org\.freedesktop\.portal\.Desktop[[:space:]]'; then
            report PASS "The desktop portal owns its D-Bus service name"
        else
            report SKIP "The portal service is not active; it starts on demand when an app requests it"
        fi
    else
        report SKIP "Portal runtime checks require a logged-in Wayland session"
    fi
}

check_niri_session() {
    local desktop="${XDG_CURRENT_DESKTOP:-}"

    if [[ "${XDG_SESSION_TYPE:-}" != wayland || -z "${WAYLAND_DISPLAY:-}" ]]; then
        report SKIP "Niri session validation requires a logged-in Wayland session"
        return
    fi

    if [[ "${desktop,,}" != *niri* ]]; then
        report WARN "The current Wayland session is not identified as Niri ($desktop)"
        return
    fi

    if ! command -v niri >/dev/null 2>&1; then
        report FAIL "Niri session is active, but the niri command is missing"
    elif niri validate >/dev/null 2>&1; then
        report PASS "Niri configuration validates successfully"
    else
        report FAIL "Niri configuration validation failed; run 'niri validate' for details"
    fi
}

check_login_manager() {
    local manager=""
    local service

    for service in greetd.service sddm.service; do
        if systemctl is-enabled --quiet "$service" >/dev/null 2>&1; then
            manager="$service"
            break
        fi
    done

    if [[ -z "$manager" ]]; then
        report WARN "Neither greetd nor SDDM is enabled"
        return
    fi

    report PASS "$manager is enabled"
    if system_service_active "$manager"; then
        report PASS "$manager is active"
    else
        report WARN "$manager is not active; reboot after installation or inspect its service logs"
    fi
}

check_boot_and_secure_boot() {
    local bootctl_status=""
    local secure_boot_state="unknown"
    local efivar
    local value
    local grub_config=""

    if command -v bootctl >/dev/null 2>&1; then
        bootctl_status="$(bootctl status --no-pager 2>/dev/null || true)"
    fi

    if printf '%s\n' "$bootctl_status" | grep -Eiq 'Product:[[:space:]]*systemd-boot'; then
        report PASS "systemd-boot is the detected bootloader"
    elif [[ -f /boot/grub/grub.cfg ]]; then
        grub_config="/boot/grub/grub.cfg"
        report PASS "GRUB configuration found at $grub_config"
    elif [[ -f /boot/grub2/grub.cfg ]]; then
        grub_config="/boot/grub2/grub.cfg"
        report PASS "GRUB configuration found at $grub_config"
    else
        report WARN "Could not identify a supported systemd-boot or GRUB setup"
    fi

    if printf '%s\n' "$bootctl_status" | grep -Eiq 'Secure Boot:[[:space:]]*enabled'; then
        secure_boot_state="enabled"
    elif printf '%s\n' "$bootctl_status" | grep -Eiq 'Secure Boot:[[:space:]]*disabled'; then
        secure_boot_state="disabled"
    elif command -v mokutil >/dev/null 2>&1; then
        local mokutil_status
        mokutil_status="$(mokutil --sb-state 2>/dev/null || true)"
        if printf '%s\n' "$mokutil_status" | grep -Eiq 'SecureBoot enabled'; then
            secure_boot_state="enabled"
        elif printf '%s\n' "$mokutil_status" | grep -Eiq 'SecureBoot disabled'; then
            secure_boot_state="disabled"
        fi
    fi

    if [[ "$secure_boot_state" == unknown ]]; then
        for efivar in /sys/firmware/efi/efivars/SecureBoot-*; do
            [[ -r "$efivar" ]] || continue
            value="$(od -An -j4 -N1 -tu1 "$efivar" 2>/dev/null | tr -d '[:space:]')"
            case "$value" in
                1) secure_boot_state="enabled" ;;
                0) secure_boot_state="disabled" ;;
            esac
            break
        done
    fi

    case "$secure_boot_state" in
        enabled)
            report WARN "Secure Boot is enabled; this installer does not manage signing keys"
            if command -v sbctl >/dev/null 2>&1; then
                if sbctl verify >/dev/null 2>&1; then
                    report PASS "sbctl verification found no unsigned EFI files"
                else
                    report WARN "sbctl reports unsigned or unverifiable EFI files; review 'sbctl verify'"
                fi
            else
                report WARN "sbctl is unavailable; the Secure Boot signing chain was not verified"
            fi
            ;;
        disabled)
            report WARN "Secure Boot is disabled"
            ;;
        *)
            report WARN "Secure Boot state could not be determined"
            ;;
    esac
}

check_disk_space() {
    local available_kb

    if ! available_kb="$(df -Pk / 2>/dev/null | awk 'NR == 2 { print $4 }')" ||
        [[ ! "$available_kb" =~ ^[0-9]+$ ]]; then
        report WARN "Could not determine free space on the root filesystem"
    elif (( available_kb < 5 * 1024 * 1024 )); then
        report WARN "Less than 5 GiB is available on the root filesystem"
    else
        report PASS "At least 5 GiB is available on the root filesystem"
    fi
}

run_doctor() {
    printf 'Arch Dots system check (read-only)\n\n'
    check_kernel_and_microcode
    detect_gpu_devices
    check_vulkan_acceleration
    check_network
    check_audio
    check_wayland_portals
    check_niri_session
    check_login_manager
    check_boot_and_secure_boot
    check_disk_space

    printf '\nSummary: %d passed, %d warning(s), %d failed, %d skipped\n' \
        "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"

    (( FAIL_COUNT == 0 ))
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    case "${1:-}" in
        -h|--help)
            usage
            exit 0
            ;;
        "")
            run_doctor
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
fi
