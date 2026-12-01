#!/bin/sh
# Removes Hush.app and the hush CLI installed by install.sh.
#
#   curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/uninstall.sh | sh
#
# Honors the same HUSH_PREFIX / HUSH_APP_DIR / HUSH_BIN_DIR overrides as install.sh.
# Never prompts.
set -eu

say() { printf '%s\n' "hush: $*"; }

[ "$(uname -s)" = Darwin ] || { echo "hush: only macOS is supported" >&2; exit 1; }

PREFIX=${HUSH_PREFIX:-$HOME}
APP_DIR=${HUSH_APP_DIR:-$PREFIX/Applications}
BIN_DIR=${HUSH_BIN_DIR:-$PREFIX/.local/bin}
APP=$APP_DIR/Hush.app
CLI=$BIN_DIR/hush
CERT_NAME="Hush Local Signing"

# A cargo runner left pointing at a deleted hush binary would break every
# `cargo run`/`cargo test`, so undo it while the CLI still exists.
if [ -x "$CLI" ]; then
  if "$CLI" cargo uninstall-runner --yes >/dev/null 2>&1; then
    say "removed the hush cargo runner (if it was installed)"
  else
    say "warning: could not run 'hush cargo uninstall-runner'; check ~/.cargo/config.toml for a 'runner' entry that mentions hush"
  fi
fi

if pgrep -x HushBar >/dev/null 2>&1; then
  pkill -x HushBar 2>/dev/null || true
  say "quit the Hush menu bar app"
fi

if [ -e "$APP" ]; then
  rm -rf "$APP"
  say "removed $APP"
fi

if [ -L "$CLI" ] || [ -f "$CLI" ]; then
  rm -f "$CLI"
  say "removed $CLI"
fi

cat <<EOF

hush is uninstalled. Some changes were intentionally left in place:
  - Keychain access changes made by 'hush fix chrome' / 'hush fix keychain'.
    They only affect which apps may read those items without a prompt.
  - The local code-signing certificate from 'hush signing setup'. To remove it:
      security delete-certificate -c "$CERT_NAME" ~/Library/Keychains/login.keychain-db
    (List it first with: security find-certificate -c "$CERT_NAME" -a)
  - Binaries hush already signed stay signed; they keep working.
EOF
