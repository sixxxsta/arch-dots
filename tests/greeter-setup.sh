#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/arch-dots-greeter.XXXXXX")"

cleanup() {
    rm -rf -- "$TEST_ROOT"
}
trap cleanup EXIT

mkdir -p "$TEST_ROOT/bin"
export GREETER_TEST_LOG="$TEST_ROOT/commands.log"

for command_name in dms-greeter niri; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_ROOT/bin/$command_name"
    chmod +x "$TEST_ROOT/bin/$command_name"
done
PATH="$TEST_ROOT/bin:$PATH"
export PATH

source "$REPO_ROOT/lib/greeter.sh"

sudo() {
    printf 'sudo %s\n' "$*" >> "$GREETER_TEST_LOG"
    command "$@"
}

cat > "$TEST_ROOT/bin/dms-greeter" <<'EOF'
#!/usr/bin/env bash
printf 'dms-greeter %s\n' "$*" >> "$GREETER_TEST_LOG"
[[ "$*" == "install --yes --compositor niri" ]]
EOF
chmod +x "$TEST_ROOT/bin/dms-greeter"

export DMS_LEGACY_SESSION_FILE="$TEST_ROOT/niri-dms.desktop"
printf 'obsolete duplicate session\n' > "$DMS_LEGACY_SESSION_FILE"
setup_greeter "$REPO_ROOT"
grep -Fq 'dms-greeter install --yes --compositor niri' "$GREETER_TEST_LOG"
[[ ! -e "$DMS_LEGACY_SESSION_FILE" ]]

rm -f "$TEST_ROOT/bin/niri"
: > "$GREETER_TEST_LOG"
if setup_greeter "$REPO_ROOT"; then
    printf 'Greeter setup should reject a missing Niri compositor.\n' >&2
    exit 1
fi
if grep -Fq 'dms-greeter install' "$GREETER_TEST_LOG"; then
    printf 'DMS Greeter must not be configured without Niri.\n' >&2
    exit 1
fi

printf 'DMS Greeter setup tests passed.\n'
