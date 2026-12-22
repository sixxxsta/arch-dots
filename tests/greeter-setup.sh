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

for command_name in cage regreet niri-session; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_ROOT/bin/$command_name"
    chmod +x "$TEST_ROOT/bin/$command_name"
done
PATH="$TEST_ROOT/bin:$PATH"
export PATH

source "$REPO_ROOT/lib/greeter.sh"

sudo() {
    printf 'sudo %s\n' "$*" >> "$GREETER_TEST_LOG"
    if [[ "$1" == "tee" ]]; then
        cat >> "$GREETER_TEST_LOG"
    fi
}

systemctl() {
    printf 'systemctl %s\n' "$*" >> "$GREETER_TEST_LOG"
    return 1
}

setup_greeter "$REPO_ROOT"

config_line="$(grep -nF 'sudo tee /etc/greetd/config.toml' "$GREETER_TEST_LOG" | cut -d: -f1)"
session_line="$(grep -nF 'sudo tee /usr/share/wayland-sessions/niri-dms.desktop' "$GREETER_TEST_LOG" | cut -d: -f1)"
enable_line="$(grep -nF 'sudo systemctl enable greetd.service' "$GREETER_TEST_LOG" | cut -d: -f1)"
[[ "$config_line" -lt "$enable_line" ]]
[[ "$session_line" -lt "$enable_line" ]]

grep -Fq 'sudo tee /usr/local/bin/start-regreet' "$GREETER_TEST_LOG"
grep -Fq 'sudo install -D -m 0644' "$GREETER_TEST_LOG"
grep -Fq 'path = "/usr/share/backgrounds/arch-dots-login.jpg"' "$GREETER_TEST_LOG"
grep -Fq 'theme_name = "catppuccin-mocha-mauve-standard+default"' "$GREETER_TEST_LOG"
grep -Fq 'regreet --style /etc/greetd/regreet.css' "$GREETER_TEST_LOG"
grep -Fq 'Name=Niri (DMS)' "$GREETER_TEST_LOG"

rm -f "$TEST_ROOT/bin/niri-session"
: > "$GREETER_TEST_LOG"
if setup_greeter "$REPO_ROOT"; then
    printf 'Greeter setup should reject a missing Niri session command.\n' >&2
    exit 1
fi
if grep -Fq 'systemctl enable greetd.service' "$GREETER_TEST_LOG"; then
    printf 'greetd must not be enabled without a working Niri session command.\n' >&2
    exit 1
fi

printf 'Greeter setup ordering tests passed.\n'
