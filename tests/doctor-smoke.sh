#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/arch-dots-doctor.XXXXXX")"

cleanup() {
    rm -rf -- "$TEST_ROOT"
}
trap cleanup EXIT

mkdir -p "$TEST_ROOT/bin"
export DOCTOR_TEST_LOG="$TEST_ROOT/commands.log"

cat > "$TEST_ROOT/bin/pacman" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "-Q" ]]
EOF

cat > "$TEST_ROOT/bin/lspci" <<'EOF'
#!/usr/bin/env bash
if [[ "${DOCTOR_TEST_UNBOUND_GPU:-false}" == "true" ]]; then
    cat <<'PCI'
0000:00:02.0 VGA compatible controller [0300]: Mock Intel GPU [8086:1234]
0000:01:00.0 3D controller [0302]: Mock AMD GPU [1002:1234]
PCI
    exit 0
fi
cat <<'PCI'
0000:00:02.0 VGA compatible controller [0300]: Mock Intel GPU [8086:1234]
	Kernel driver in use: i915
0000:01:00.0 3D controller [0302]: Mock AMD GPU [1002:1234]
	Kernel driver in use: amdgpu
PCI
EOF

cat > "$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$DOCTOR_TEST_LOG"
case " $* " in
    *" enable "*|*" disable "*|*" start "*|*" stop "*|*" restart "*|*" reload "*)
        exit 90
        ;;
esac
case " $* " in
    *" is-enabled --quiet greetd.service "*|*" is-active --quiet greetd.service "*)
        [[ "${DOCTOR_TEST_DM:-greetd}" == "greetd" ]]
        exit
        ;;
    *" is-enabled --quiet sddm.service "*|*" is-active --quiet sddm.service "*)
        [[ "${DOCTOR_TEST_DM:-greetd}" == "sddm" ]]
        exit
        ;;
esac
exit 0
EOF

cat > "$TEST_ROOT/bin/ip" <<'EOF'
#!/usr/bin/env bash
printf 'default via 192.0.2.1 dev eth0\n'
EOF

cat > "$TEST_ROOT/bin/nmcli" <<'EOF'
#!/usr/bin/env bash
printf 'connected\n'
EOF

cat > "$TEST_ROOT/bin/wpctl" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "get-volume" ]] && printf 'Volume: 0.50\n'
EOF

cat > "$TEST_ROOT/bin/vulkaninfo" <<'EOF'
#!/usr/bin/env bash
printf 'Devices:\nGPU0:\n  deviceName = Mock Vulkan GPU\n'
EOF

cat > "$TEST_ROOT/bin/niri" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "validate" ]]
EOF

cat > "$TEST_ROOT/bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf 'NAME PID PROCESS USER CONNECTION UNIT SESSION DESCRIPTION\n'
printf 'org.freedesktop.portal.Desktop 123 portal mock - - - -\n'
EOF

cat > "$TEST_ROOT/bin/bootctl" <<'EOF'
#!/usr/bin/env bash
printf 'Product: systemd-boot\nSecure Boot: disabled\n'
EOF

chmod +x "$TEST_ROOT/bin/"*
PATH="$TEST_ROOT/bin:$PATH"
export PATH
export XDG_SESSION_TYPE=wayland
export WAYLAND_DISPLAY=wayland-1
export XDG_CURRENT_DESKTOP=niri

output="$(bash "$REPO_ROOT/scripts/doctor.sh")"
printf '%s\n' "$output"
grep -Fq '[PASS] All 2 detected display controller(s) have an active kernel driver' <<< "$output"
grep -Fq '[PASS] A default network route is configured' <<< "$output"
grep -Fq '[PASS] A default audio output is available' <<< "$output"
grep -Fq '[PASS] Vulkan detected a graphics device' <<< "$output"
grep -Fq '[PASS] Wayland portal packages are installed' <<< "$output"
grep -Fq '[PASS] The desktop portal owns its D-Bus service name' <<< "$output"
grep -Fq '[PASS] Niri configuration validates successfully' <<< "$output"
! grep -Fq '[FAIL]' <<< "$output"
! grep -Eq ' (enable|disable|start|stop|restart|reload) ' "$DOCTOR_TEST_LOG"

DOCTOR_TEST_DM=sddm bash "$REPO_ROOT/scripts/doctor.sh" > "$TEST_ROOT/sddm.log"
grep -Fq '[PASS] sddm.service is enabled' "$TEST_ROOT/sddm.log"
grep -Fq '[PASS] sddm.service is active' "$TEST_ROOT/sddm.log"

if DOCTOR_TEST_UNBOUND_GPU=true bash "$REPO_ROOT/scripts/doctor.sh" > "$TEST_ROOT/unbound.log"; then
    printf 'Doctor should fail when detected GPUs have no bound kernel driver.\n' >&2
    exit 1
fi
grep -Fq '[FAIL] 2 of 2 display controller(s) have no active kernel driver' "$TEST_ROOT/unbound.log"

printf 'Doctor read-only smoke tests passed.\n'
