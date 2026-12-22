#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/arch-dots-hardware.XXXXXX")"

cleanup() {
    rm -rf -- "$TEST_ROOT"
}
trap cleanup EXIT

log_info() { :; }
log_warn() { :; }
log_error() { printf '%s\n' "$*" >&2; }
log_success() { :; }

mkdir -p \
    "$TEST_ROOT/bin" \
    "$TEST_ROOT/pci/0000:00:02.0" \
    "$TEST_ROOT/pci/0000:01:00.0" \
    "$TEST_ROOT/modules/6.12.1" \
    "$TEST_ROOT/modules/6.6.1" \
    "$TEST_ROOT/esp/loader/entries"

cat > "$TEST_ROOT/bin/lspci" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$GPU_DESCRIPTION"
EOF

cat > "$TEST_ROOT/bin/sudo" <<'EOF'
#!/usr/bin/env bash
exec "$@"
EOF

cat > "$TEST_ROOT/bin/modinfo" <<'EOF'
#!/usr/bin/env bash
[[ "${NVIDIA_MODULE_MISSING:-false}" != "true" ]]
EOF

cat > "$TEST_ROOT/bin/dkms" <<'EOF'
#!/usr/bin/env bash
printf 'dkms %s\n' "$*" >> "$HARDWARE_TEST_LOG"
EOF

cat > "$TEST_ROOT/bin/depmod" <<'EOF'
#!/usr/bin/env bash
printf 'depmod %s\n' "$*" >> "$HARDWARE_TEST_LOG"
EOF

cat > "$TEST_ROOT/bin/modprobe" <<'EOF'
#!/usr/bin/env bash
printf 'modprobe %s\n' "$*" >> "$HARDWARE_TEST_LOG"
[[ "${NVIDIA_MODPROBE_FAIL:-false}" != "true" ]]
EOF

cat > "$TEST_ROOT/bin/nvidia-smi" <<'EOF'
#!/usr/bin/env bash
printf 'nvidia-smi %s\n' "$*" >> "$HARDWARE_TEST_LOG"
[[ "${NVIDIA_SMI_FAIL:-false}" != "true" ]] || exit 1
printf 'Mock GeForce GPU\n'
EOF

cat > "$TEST_ROOT/bin/grub-mkconfig" <<'EOF'
#!/usr/bin/env bash
[[ "${GRUB_MKCONFIG_FAIL:-false}" != "true" ]] || exit 1
while (($#)); do
    if [[ "$1" == "-o" ]]; then
        output="$2"
        break
    fi
    shift
done
args="$(sed -n 's/^GRUB_CMDLINE_LINUX_DEFAULT="\([^"]*\)"$/\1/p' "$GRUB_TEST_DEFAULTS")"
printf 'linux /vmlinuz-linux root=PARTUUID=test %s\n' "$args" > "$output"
EOF

chmod +x "$TEST_ROOT/bin/"*
PATH="$TEST_ROOT/bin:$PATH"
export PATH
HARDWARE_TEST_LOG="$TEST_ROOT/hardware.log"
export HARDWARE_TEST_LOG

source "$REPO_ROOT/lib/hardware.sh"

printf '0x030000\n' > "$TEST_ROOT/pci/0000:00:02.0/class"
printf '0x8086\n' > "$TEST_ROOT/pci/0000:00:02.0/vendor"
printf '0x030200\n' > "$TEST_ROOT/pci/0000:01:00.0/class"
printf '0x10de\n' > "$TEST_ROOT/pci/0000:01:00.0/vendor"
printf 'vendor_id : GenuineIntel\n' > "$TEST_ROOT/cpuinfo"
printf 'linux\n' > "$TEST_ROOT/modules/6.12.1/pkgbase"
printf 'linux-lts\n' > "$TEST_ROOT/modules/6.6.1/pkgbase"

GPU_DESCRIPTION='NVIDIA Corporation AD106 [GeForce RTX 4060] [10de:2882]'
export GPU_DESCRIPTION
detect_hardware "$REPO_ROOT" "$TEST_ROOT/pci" "$TEST_ROOT/cpuinfo" "$TEST_ROOT/modules"
[[ "$CPU_MICROCODE_PACKAGE" == "intel-ucode" ]]
[[ "$NVIDIA_DRIVER_KIND" == "open" ]]
[[ "$NVIDIA_DRIVER_PACKAGE_FILE" == "$REPO_ROOT/packages/nvidia-open.txt" ]]
[[ ${#NVIDIA_HEADERS[@]} -eq 2 ]]
[[ " ${HARDWARE_GPU_VENDORS[*]} " == *" Intel "* ]]
[[ " ${HARDWARE_GPU_VENDORS[*]} " == *" NVIDIA "* ]]

printf 'vendor_id : AuthenticAMD\n' > "$TEST_ROOT/cpuinfo"
printf '0x1002\n' > "$TEST_ROOT/pci/0000:00:02.0/vendor"
GPU_DESCRIPTION='NVIDIA Corporation GP106 [GeForce GTX 1060] [10de:1c03]'
export GPU_DESCRIPTION
detect_hardware "$REPO_ROOT" "$TEST_ROOT/pci" "$TEST_ROOT/cpuinfo" "$TEST_ROOT/modules"
[[ "$CPU_MICROCODE_PACKAGE" == "amd-ucode" ]]
[[ "$NVIDIA_DRIVER_KIND" == "proprietary" ]]
[[ "$NVIDIA_DRIVER_PACKAGE_FILE" == "$REPO_ROOT/packages/nvidia.txt" ]]
[[ " ${HARDWARE_GPU_VENDORS[*]} " == *" AMD "* ]]

GPU_DESCRIPTION='NVIDIA Corporation GF108 [GeForce GT 430] [10de:0de1]'
export GPU_DESCRIPTION
if detect_hardware "$REPO_ROOT" "$TEST_ROOT/pci" "$TEST_ROOT/cpuinfo" "$TEST_ROOT/modules"; then
    printf 'A legacy NVIDIA model should not be selected automatically.\n' >&2
    exit 1
fi

GPU_DESCRIPTION='NVIDIA Corporation Device [10de:1234]'
export GPU_DESCRIPTION
if detect_hardware "$REPO_ROOT" "$TEST_ROOT/pci" "$TEST_ROOT/cpuinfo" "$TEST_ROOT/modules"; then
    printf 'An unrecognized NVIDIA model should fail closed.\n' >&2
    exit 1
fi

ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE=proprietary
export ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE
detect_hardware "$REPO_ROOT" "$TEST_ROOT/pci" "$TEST_ROOT/cpuinfo" "$TEST_ROOT/modules"
[[ "$NVIDIA_DRIVER_KIND" == "proprietary" ]]
validate_nvidia_kernel_module
grep -Fq 'modprobe nvidia' "$HARDWARE_TEST_LOG"
grep -Fq 'nvidia-smi --query-gpu=name --format=csv,noheader' "$HARDWARE_TEST_LOG"
if NVIDIA_MODULE_MISSING=true validate_nvidia_kernel_module; then
    grep -Fq 'dkms autoinstall -k' "$HARDWARE_TEST_LOG"
    grep -Fq 'depmod -a' "$HARDWARE_TEST_LOG"
else
    printf 'NVIDIA DKMS rebuild should recover the missing module in the mock test.\n' >&2
    exit 1
fi
: > "$HARDWARE_TEST_LOG"
if NVIDIA_MODPROBE_FAIL=true validate_nvidia_kernel_module; then
    printf 'NVIDIA module validation should fail when modprobe fails.\n' >&2
    exit 1
fi
grep -Fq 'dkms autoinstall -k' "$HARDWARE_TEST_LOG"
unset ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE

printf 'microcode payload\n' > "$TEST_ROOT/esp/intel-ucode.img"
cat > "$TEST_ROOT/esp/loader/entries/arch.conf" <<'EOF'
title Arch
linux /vmlinuz-linux
initrd /initramfs-linux.img
options root=PARTUUID=test rw
EOF

configure_systemd_boot_microcode "intel-ucode.img" "$TEST_ROOT/esp"
[[ "$(awk '$1 == "initrd" { print $2; exit }' "$TEST_ROOT/esp/loader/entries/arch.conf")" == "/intel-ucode.img" ]]
grep -Fq 'initrd /initramfs-linux.img' "$TEST_ROOT/esp/loader/entries/arch.conf"
[[ "$(find "$TEST_ROOT/esp/loader/entries" -name 'arch.conf.backup-*' | wc -l)" -eq 1 ]]

configure_systemd_boot_microcode "intel-ucode.img" "$TEST_ROOT/esp"
[[ "$(find "$TEST_ROOT/esp/loader/entries" -name 'arch.conf.backup-*' | wc -l)" -eq 1 ]]

mkdir -p "$TEST_ROOT/quiet-esp/loader/entries"
cat > "$TEST_ROOT/quiet-esp/loader/entries/arch.conf" <<'EOF'
title Arch
linux /vmlinuz-linux
options root=PARTUUID=test rw
EOF
cat > "$TEST_ROOT/quiet-esp/loader/entries/arch-uki.conf" <<'EOF'
title Arch UKI
efi /EFI/Linux/arch.efi
options root=PARTUUID=test rw
EOF
configure_systemd_boot_quiet "$TEST_ROOT/quiet-esp"
grep -Fq 'options root=PARTUUID=test rw quiet loglevel=3 systemd.show_status=auto' \
    "$TEST_ROOT/quiet-esp/loader/entries/arch.conf"
grep -Fq 'options root=PARTUUID=test rw' "$TEST_ROOT/quiet-esp/loader/entries/arch-uki.conf"
[[ "$(find "$TEST_ROOT/quiet-esp/loader/entries" -name 'arch.conf.backup-*' | wc -l)" -eq 1 ]]
configure_systemd_boot_quiet "$TEST_ROOT/quiet-esp"
[[ "$(find "$TEST_ROOT/quiet-esp/loader/entries" -name 'arch.conf.backup-*' | wc -l)" -eq 1 ]]

mkdir -p "$TEST_ROOT/grub"
printf 'GRUB_CMDLINE_LINUX_DEFAULT="rw"\n' > "$TEST_ROOT/grub/default"
printf 'old grub config\n' > "$TEST_ROOT/grub/grub.cfg"
export GRUB_TEST_DEFAULTS="$TEST_ROOT/grub/default"
configure_grub_quiet "$TEST_ROOT/grub/default" "$TEST_ROOT/grub/grub.cfg"
grep -Fq 'GRUB_CMDLINE_LINUX_DEFAULT="rw quiet loglevel=3 systemd.show_status=auto"' \
    "$TEST_ROOT/grub/default"
grep -Fq 'quiet loglevel=3 systemd.show_status=auto' "$TEST_ROOT/grub/grub.cfg"
[[ "$(find "$TEST_ROOT/grub" -name 'default.backup-*' | wc -l)" -eq 1 ]]
[[ "$(find "$TEST_ROOT/grub" -name 'grub.cfg.backup-*' | wc -l)" -eq 1 ]]

mkdir -p "$TEST_ROOT/grub-fail"
printf 'GRUB_CMDLINE_LINUX_DEFAULT="rw"\n' > "$TEST_ROOT/grub-fail/default"
printf 'old grub config\n' > "$TEST_ROOT/grub-fail/grub.cfg"
export GRUB_TEST_DEFAULTS="$TEST_ROOT/grub-fail/default"
if GRUB_MKCONFIG_FAIL=true configure_grub_quiet \
    "$TEST_ROOT/grub-fail/default" "$TEST_ROOT/grub-fail/grub.cfg"; then
    printf 'GRUB option update should fail when grub-mkconfig fails.\n' >&2
    exit 1
fi
grep -Fxq 'GRUB_CMDLINE_LINUX_DEFAULT="rw"' "$TEST_ROOT/grub-fail/default"
grep -Fxq 'old grub config' "$TEST_ROOT/grub-fail/grub.cfg"

printf 'Hardware detection, microcode, and quiet boot tests passed.\n'
