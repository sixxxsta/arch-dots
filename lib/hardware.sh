#!/usr/bin/env bash

HARDWARE_GPU_VENDORS=()
HARDWARE_GPU_PACKAGE_FILES=()
CPU_MICROCODE_PACKAGE=""
CPU_MICROCODE_IMAGE=""
NVIDIA_DRIVER_PACKAGE_FILE=""
NVIDIA_DRIVER_KIND=""
NVIDIA_HEADERS=()

add_hardware_gpu() {
    local vendor="$1"
    local package_file="$2"
    local existing

    for existing in "${HARDWARE_GPU_VENDORS[@]}"; do
        [[ "$existing" == "$vendor" ]] && return 0
    done

    HARDWARE_GPU_VENDORS+=("$vendor")
    if [[ -n "$package_file" ]]; then
        HARDWARE_GPU_PACKAGE_FILES+=("$package_file")
    fi
}

is_legacy_nvidia_model() {
    local model="$1"
    local model_number

    if [[ "$model" =~ (gtx|gts|gt)[[:space:]]+([0-9]{3,4}) ]]; then
        model_number=$((10#${BASH_REMATCH[2]}))
        if (( (model_number >= 400 && model_number < 700) ||
              (model_number >= 700 && model_number < 750) ||
              (model_number >= 760 && model_number < 900) )); then
            return 0
        fi
    fi

    [[ "$model" =~ quadro[[:space:]]+k[0-9]+ ]] ||
        [[ "$model" =~ tesla[[:space:]]+k[0-9]+ ]] ||
        [[ "$model" =~ nvs[[:space:]]+[0-9]+ ]] ||
        [[ "$model" =~ geforce[[:space:]]+(2|3)[0-9]{2}([[:space:]]|$) ]] ||
        [[ "$model" =~ geforce[[:space:]]+(8|9)[0-9]{3}([[:space:]]|$) ]]
}

classify_nvidia_device() {
    local pci_address="$1"
    local details
    local model
    local override="${ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE:-}"

    if [[ -n "$override" && "$override" != "open" && "$override" != "proprietary" ]]; then
        log_error "Invalid ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE value: $override"
        return 1
    fi

    if [[ "$override" == "open" || "$override" == "proprietary" ]]; then
        NVIDIA_DEVICE_KIND="$override"
        return 0
    fi

    if ! command -v lspci >/dev/null 2>&1; then
        log_error "pciutils is required to identify the NVIDIA GPU generation"
        return 1
    fi

    if ! details="$(lspci -nn -s "$pci_address" 2>/dev/null)"; then
        log_error "Could not read NVIDIA device details for $pci_address"
        return 1
    fi

    model="${details,,}"

    if is_legacy_nvidia_model "$model"; then
        log_error "NVIDIA model requires a legacy driver branch and will not be installed automatically: $details"
        log_info "Choose and install a compatible legacy package manually; do not force the current DKMS driver"
        return 1
    fi

    if [[ "$model" =~ rtx[[:space:]]+([a-z]+[[:space:]]+)?[1-9][0-9]{3} ]] ||
        [[ "$model" =~ gtx[[:space:]]+16[0-9]{2} ]] ||
        [[ "$model" =~ (^|[[:space:]])(tesla[[:space:]]+)?t[[:space:]]*[0-9]{1,4}([[:space:]]|$) ]] ||
        [[ "$model" =~ (nvidia[[:space:]]+)?(a[[:space:]]*[0-9]{1,3}|l[[:space:]]*[0-9]{1,2}|h[[:space:]]*[0-9]{2,3}|b[[:space:]]*[0-9]{2,3}) ]]; then
        NVIDIA_DEVICE_KIND="open"
        return 0
    fi

    if [[ "$model" =~ (gtx|gts|gt)[[:space:]]+[0-9]{3,4} ]] ||
        [[ "$model" =~ quadro[[:space:]]+[kmnpq][0-9]+ ]] ||
        [[ "$model" =~ tesla[[:space:]]+[kmnpv][0-9]+ ]] ||
        [[ "$model" =~ nvs[[:space:]]+[0-9]+ ]] ||
        [[ "$model" =~ geforce[[:space:]]+mx[0-9]{3,4} ]] ||
        [[ "$model" =~ geforce[[:space:]]+[0-9]{3,4}(m|mx)? ]]; then
        NVIDIA_DEVICE_KIND="proprietary"
        return 0
    fi

    log_error "NVIDIA model is not recognized safely: ${details:-$pci_address}"
    log_info "Review the GPU generation, then rerun with ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE=open or proprietary"
    return 1
}

detect_nvidia_kernel_headers() {
    local modules_dir="$1"
    local pkgbase_file
    local kernel_base
    local header_package
    local existing

    NVIDIA_HEADERS=()
    for pkgbase_file in "$modules_dir"/*/pkgbase; do
        [[ -r "$pkgbase_file" ]] || continue
        IFS= read -r kernel_base < "$pkgbase_file" || continue
        [[ -n "$kernel_base" ]] || continue
        header_package="${kernel_base}-headers"

        for existing in "${NVIDIA_HEADERS[@]}"; do
            [[ "$existing" == "$header_package" ]] && continue 2
        done

        NVIDIA_HEADERS+=("$header_package")
    done

    if (( ${#NVIDIA_HEADERS[@]} == 0 )); then
        log_error "No installed kernel pkgbase metadata found under $modules_dir"
        log_info "Install the matching kernel headers manually, then rerun the installer"
        return 1
    fi
}

rebuild_nvidia_kernel_module() {
    local kernel_release="$1"

    if ! sudo dkms autoinstall -k "$kernel_release"; then
        log_error "DKMS could not build NVIDIA modules for kernel $kernel_release"
        if command -v dkms >/dev/null 2>&1; then
            dkms status || log_warn "Could not read DKMS status"
        fi
        return 1
    fi
    sudo depmod -a "$kernel_release"
}

validate_nvidia_kernel_module() {
    local kernel_release
    local gpu_names
    local rebuilt=false

    [[ -n "$NVIDIA_DRIVER_PACKAGE_FILE" ]] || return 0

    kernel_release="$(uname -r)"
    if ! modinfo -k "$kernel_release" nvidia >/dev/null 2>&1; then
        log_warn "NVIDIA module is missing for the running kernel; rebuilding DKMS modules"
        rebuild_nvidia_kernel_module "$kernel_release" || return 1
        rebuilt=true
    fi

    if ! sudo modprobe nvidia; then
        if [[ "$rebuilt" != true ]]; then
            log_warn "Could not load the NVIDIA module; retrying after a DKMS rebuild"
            rebuild_nvidia_kernel_module "$kernel_release" || return 1
        fi
        if ! sudo modprobe nvidia; then
            log_error "Could not load the NVIDIA kernel module for $kernel_release"
            log_info "Check 'dkms status' and 'sudo journalctl -b -k' for the module build/load error"
            return 1
        fi
    fi

    if ! command -v nvidia-smi >/dev/null 2>&1; then
        log_error "nvidia-smi is unavailable after installing the NVIDIA driver"
        return 1
    fi

    if ! gpu_names="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>&1)"; then
        log_error "The NVIDIA module loaded, but nvidia-smi cannot communicate with the GPU"
        log_info "$gpu_names"
        log_info "Check 'sudo journalctl -b -k' for the NVIDIA kernel error"
        return 1
    fi

    log_success "NVIDIA kernel module is active: ${gpu_names//$'\n'/, }"
}

has_non_nvidia_gpu() {
    local vendor

    for vendor in "${HARDWARE_GPU_VENDORS[@]}"; do
        [[ "$vendor" != "NVIDIA" ]] && return 0
    done
    return 1
}

detect_hardware() {
    local repo_dir="$1"
    local pci_devices_dir="${2:-/sys/bus/pci/devices}"
    local cpuinfo_file="${3:-/proc/cpuinfo}"
    local modules_dir="${4:-/usr/lib/modules}"
    local cpu_vendor=""
    local device_dir
    local pci_class
    local pci_vendor
    local pci_address
    local nvidia_device_dirs=()
    HARDWARE_GPU_VENDORS=()
    HARDWARE_GPU_PACKAGE_FILES=()
    CPU_MICROCODE_PACKAGE=""
    CPU_MICROCODE_IMAGE=""
    NVIDIA_DRIVER_PACKAGE_FILE=""
    NVIDIA_DRIVER_KIND=""
    NVIDIA_HEADERS=()

    if [[ -r "$cpuinfo_file" ]]; then
        cpu_vendor="$(awk -F: '/^vendor_id[[:space:]]*:/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' "$cpuinfo_file")"
    fi

    case "$cpu_vendor" in
        GenuineIntel)
            CPU_MICROCODE_PACKAGE="intel-ucode"
            CPU_MICROCODE_IMAGE="intel-ucode.img"
            log_info "Detected Intel CPU; Intel microcode will be installed"
            ;;
        AuthenticAMD)
            CPU_MICROCODE_PACKAGE="amd-ucode"
            CPU_MICROCODE_IMAGE="amd-ucode.img"
            log_info "Detected AMD CPU; AMD microcode will be installed"
            ;;
        "")
            log_warn "Could not determine CPU vendor; skipping automatic microcode selection"
            ;;
        *)
            log_info "CPU vendor '$cpu_vendor' has no automatic microcode package in this installer"
            ;;
    esac

    if [[ ! -d "$pci_devices_dir" ]]; then
        log_error "PCI device information is unavailable: $pci_devices_dir"
        return 1
    fi

    for device_dir in "$pci_devices_dir"/*; do
        [[ -r "$device_dir/class" && -r "$device_dir/vendor" ]] || continue
        IFS= read -r pci_class < "$device_dir/class" || continue
        [[ "$pci_class" == 0x03* ]] || continue
        IFS= read -r pci_vendor < "$device_dir/vendor" || continue

        case "$pci_vendor" in
            0x1002)
                add_hardware_gpu "AMD" "$repo_dir/packages/gpu-amd.txt"
                ;;
            0x8086)
                add_hardware_gpu "Intel" "$repo_dir/packages/gpu-intel.txt"
                ;;
            0x10de)
                add_hardware_gpu "NVIDIA" ""
                nvidia_device_dirs+=("$device_dir")
                ;;
        esac
    done

    if (( ${#HARDWARE_GPU_VENDORS[@]} == 0 )); then
        log_warn "No supported AMD, Intel, or NVIDIA display adapter was detected"
    else
        log_info "Detected graphics hardware: ${HARDWARE_GPU_VENDORS[*]}"
    fi

    if (( ${#nvidia_device_dirs[@]} > 0 )); then
        for device_dir in "${nvidia_device_dirs[@]}"; do
            pci_address="${device_dir##*/}"
            if ! classify_nvidia_device "$pci_address"; then
                return 1
            fi

            if [[ "$NVIDIA_DRIVER_KIND" != "proprietary" ]]; then
                NVIDIA_DRIVER_KIND="$NVIDIA_DEVICE_KIND"
            fi
        done

        if [[ "$NVIDIA_DRIVER_KIND" == "open" ]]; then
            NVIDIA_DRIVER_PACKAGE_FILE="$repo_dir/packages/nvidia-open.txt"
            log_info "NVIDIA driver selected: open kernel modules (Turing or newer)"
        else
            NVIDIA_DRIVER_PACKAGE_FILE="$repo_dir/packages/nvidia.txt"
            log_info "NVIDIA driver selected: proprietary DKMS (older supported GPUs)"
        fi

        if ! detect_nvidia_kernel_headers "$modules_dir"; then
            return 1
        fi
    fi

    return 0
}

configure_systemd_boot_microcode() {
    local microcode_image="$1"
    local esp_path="$2"
    local entries_dir="$esp_path/loader/entries"
    local entry
    local temp_entry
    local backup
    local timestamp
    local updated=0
    local already_configured=0

    if [[ ! -f "$esp_path/$microcode_image" ]]; then
        log_warn "Microcode image is not present on the systemd-boot EFI partition: $esp_path/$microcode_image"
        return 1
    fi

    if [[ ! -d "$entries_dir" ]]; then
        log_warn "No systemd-boot type-1 entries found in $entries_dir; UKI entries need separate microcode configuration"
        return 1
    fi

    timestamp="$(date +%Y%m%d-%H%M%S)"
    for entry in "$entries_dir"/*.conf; do
        [[ -f "$entry" ]] || continue

        if grep -E '^[[:space:]]*initrd[[:space:]]+' "$entry" | grep -Fq "$microcode_image"; then
            already_configured=$((already_configured + 1))
            continue
        fi
        if ! grep -Eq '^[[:space:]]*initrd[[:space:]]+' "$entry"; then
            log_warn "Skipping $entry because it has no initrd line (likely a UKI)"
            continue
        fi

        temp_entry="$(mktemp)" || return 1
        if ! awk -v line="initrd /$microcode_image" '
            !inserted && $1 == "initrd" { print line; inserted = 1 }
            { print }
            END { if (!inserted) exit 2 }
        ' "$entry" > "$temp_entry"; then
            rm -f -- "$temp_entry"
            log_warn "Could not prepare microcode update for $entry"
            continue
        fi

        backup="$entry.backup-$timestamp"
        if ! sudo cp -- "$entry" "$backup" ||
            ! sudo install -m 0644 -- "$temp_entry" "$entry"; then
            sudo cp -- "$backup" "$entry" 2>/dev/null || true
            rm -f -- "$temp_entry"
            log_error "Failed to update systemd-boot entry $entry"
            return 1
        fi

        rm -f -- "$temp_entry"
        log_success "Updated $entry (backup: $backup)"
        updated=$((updated + 1))
    done

    if (( updated == 0 )); then
        if (( already_configured > 0 )); then
            log_info "systemd-boot entries already reference $microcode_image"
            return 0
        fi
        log_warn "No systemd-boot entries were changed"
        return 1
    fi
}

configure_grub_microcode() {
    local microcode_image="$1"
    local grub_config=""
    local candidate
    local temp_config
    local backup
    local timestamp

    for candidate in /boot/grub/grub.cfg /boot/grub2/grub.cfg; do
        if [[ -f "$candidate" ]]; then
            grub_config="$candidate"
            break
        fi
    done

    if [[ -z "$grub_config" || ! -f /etc/default/grub ]] || ! command -v grub-mkconfig >/dev/null 2>&1; then
        return 1
    fi

    if grep -Fq "$microcode_image" "$grub_config"; then
        log_info "GRUB already references $microcode_image"
        return 0
    fi

    temp_config="$(mktemp)" || return 1
    if ! sudo grub-mkconfig -o "$temp_config" || ! grep -Fq "$microcode_image" "$temp_config"; then
        rm -f -- "$temp_config"
        log_warn "GRUB did not generate a microcode initrd entry"
        return 1
    fi

    timestamp="$(date +%Y%m%d-%H%M%S)"
    backup="$grub_config.backup-$timestamp"
    if ! sudo cp -- "$grub_config" "$backup" ||
        ! sudo install -m 0644 -- "$temp_config" "$grub_config"; then
        sudo cp -- "$backup" "$grub_config" 2>/dev/null || true
        rm -f -- "$temp_config"
        log_error "Failed to update GRUB configuration"
        return 1
    fi

    rm -f -- "$temp_config"
    log_success "Updated $grub_config (backup: $backup)"
}

configure_microcode_bootloader() {
    local microcode_image="$1"
    local bootctl_status=""
    local esp_path=""

    if command -v bootctl >/dev/null 2>&1; then
        bootctl_status="$(bootctl status --no-pager 2>/dev/null || true)"
    fi

    if printf '%s\n' "$bootctl_status" | grep -Eiq 'Product:[[:space:]]*systemd-boot'; then
        esp_path="$(bootctl --print-esp-path 2>/dev/null || true)"
        if [[ -z "$esp_path" ]] || ! configure_systemd_boot_microcode "$microcode_image" "$esp_path"; then
            log_warn "Could not safely update systemd-boot; review its loader entry manually"
            log_info "Add 'initrd /$microcode_image' before the existing initrd line in each applicable entry"
        fi
        return 0
    fi

    if configure_grub_microcode "$microcode_image"; then
        return 0
    fi

    log_warn "Could not safely identify a supported bootloader configuration for CPU microcode"
    log_info "For GRUB, regenerate /boot/grub/grub.cfg after installing the microcode package"
    log_info "For systemd-boot, add 'initrd /$microcode_image' before the kernel initrd line"
    return 0
}

install_hardware_support() {
    local package_file
    local description

    if [[ -n "$CPU_MICROCODE_PACKAGE" ]]; then
        install_package_array "CPU microcode" "$CPU_MICROCODE_PACKAGE" || return 1
    fi

    for package_file in "${HARDWARE_GPU_PACKAGE_FILES[@]}"; do
        case "${package_file##*/}" in
            gpu-amd.txt) description="AMD graphics support" ;;
            gpu-intel.txt) description="Intel graphics support" ;;
            *) description="Graphics support" ;;
        esac
        install_package_list "$package_file" "$description" || return 1
    done

    if (( ${#NVIDIA_HEADERS[@]} > 0 )); then
        install_package_array "Kernel headers for NVIDIA DKMS" "${NVIDIA_HEADERS[@]}" || return 1
    fi

    if [[ -n "$NVIDIA_DRIVER_PACKAGE_FILE" ]]; then
        install_package_list "$NVIDIA_DRIVER_PACKAGE_FILE" "NVIDIA graphics driver" || return 1
        if ! validate_nvidia_kernel_module; then
            if has_non_nvidia_gpu; then
                log_warn "NVIDIA could not be activated now; the detected integrated GPU remains available for the desktop"
            else
                log_error "No working fallback GPU is available; refusing to enable the graphical login"
                return 1
            fi
        fi
    fi

    if [[ -n "$CPU_MICROCODE_IMAGE" ]]; then
        configure_microcode_bootloader "$CPU_MICROCODE_IMAGE" ||
            log_warn "CPU microcode was installed, but bootloader integration failed"
    fi

    return 0
}
