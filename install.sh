#!/bin/sh
# Installs hush (CLI) and Hush.app (menu bar app) for the current user.
#
#   curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh -s -- --cli-only --no-launch
#
# Flags (environment equivalents in brackets):
#   --cli-only        install only the hush CLI          [HUSH_CLI_ONLY=1]
#   --no-launch       do not open Hush.app afterwards     [HUSH_NO_LAUNCH=1]
#   --version vX.Y.Z  install a specific release          [HUSH_VERSION=vX.Y.Z]
#   --from-source     skip the release download, build    [HUSH_FROM_SOURCE=1]
# Locations: HUSH_PREFIX (default $HOME), HUSH_APP_DIR (default
# $HUSH_PREFIX/Applications), HUSH_BIN_DIR (default $HUSH_PREFIX/.local/bin).
# HUSH_ZIP=/path/to/hush-macos-universal.zip installs from a local file.
#
# Never prompts. Re-running upgrades in place.
set -eu

REPO=${HUSH_REPO:-siddnikh/hush}
CLI_ONLY=${HUSH_CLI_ONLY:-0}
NO_LAUNCH=${HUSH_NO_LAUNCH:-0}
VERSION=${HUSH_VERSION:-}
FROM_SOURCE=${HUSH_FROM_SOURCE:-0}
ZIP=${HUSH_ZIP:-}

say() { printf '%s\n' "hush: $*"; }
die() { printf '%s\n' "hush: error: $*" >&2; exit 1; }
usage() {
  cat <<'EOF'
usage: install.sh [--cli-only] [--no-launch] [--version vX.Y.Z] [--from-source]
  env: HUSH_CLI_ONLY=1 HUSH_NO_LAUNCH=1 HUSH_VERSION=vX.Y.Z HUSH_FROM_SOURCE=1
       HUSH_PREFIX HUSH_APP_DIR HUSH_BIN_DIR HUSH_ZIP
EOF
}

while [ $# -gt 0 ]; do
  case $1 in
    --cli-only) CLI_ONLY=1 ;;
    --no-launch) NO_LAUNCH=1 ;;
    --from-source) FROM_SOURCE=1 ;;
    --version)
      [ $# -ge 2 ] || die "--version needs a value like v0.1.0"
      VERSION=$2; shift ;;
    --version=*) VERSION=${1#--version=} ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (try --cli-only, --no-launch, --version vX.Y.Z)" ;;
  esac
  shift
done

case $VERSION in
  ''|v*) ;;
  *) VERSION=v$VERSION ;;
esac

[ "$(uname -s)" = Darwin ] || die "hush only supports macOS (this is $(uname -s))."
MACOS=$(sw_vers -productVersion)
[ "${MACOS%%.*}" -ge 13 ] || die "hush needs macOS 13 or newer (this is $MACOS)."

PREFIX=${HUSH_PREFIX:-$HOME}
APP_DIR=${HUSH_APP_DIR:-$PREFIX/Applications}
BIN_DIR=${HUSH_BIN_DIR:-$PREFIX/.local/bin}
APP=$APP_DIR/Hush.app
CLI=$BIN_DIR/hush

TMP=$(mktemp -d "${TMPDIR:-/tmp}/hush-install.XXXXXX")
trap 'rm -rf "$TMP"' EXIT INT TERM

# On a Mac without Command Line Tools, /usr/bin/swiftc and /usr/bin/git are
# stubs that pop an "install developer tools" dialog. Check before touching them.
have_swiftc() {
  xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1
}

download_release() {
  if [ -n "$VERSION" ]; then
    url="https://github.com/$REPO/releases/download/$VERSION/hush-macos-universal.zip"
  else
    url="https://github.com/$REPO/releases/latest/download/hush-macos-universal.zip"
  fi
  say "downloading $url"
  curl -fsSL --retry 2 -o "$TMP/hush.zip" "$url"
}

build_from_source() {
  if [ -n "$VERSION" ]; then
    src="https://github.com/$REPO/archive/refs/tags/$VERSION.tar.gz"
  else
    src="https://github.com/$REPO/archive/refs/heads/main.tar.gz"
  fi
  if ! have_swiftc; then
    die "no prebuilt release could be downloaded, and building from source needs the Xcode Command Line Tools (swiftc), which are not installed.
  Install them with:  xcode-select --install
  then re-run this installer. Releases: https://github.com/$REPO/releases"
  fi
  say "building from source ($src); this takes a minute or two"
  mkdir -p "$TMP/src"
  curl -fsSL --retry 2 "$src" | tar -xz -C "$TMP/src" --strip-components 1 \
    || die "could not download the source from $src"
  [ -f "$TMP/src/scripts/bundle.sh" ] || die "source at $src has no scripts/bundle.sh"
  (cd "$TMP/src" && sh ./scripts/bundle.sh) || die "source build failed (see output above)"
  cp "$TMP/src/dist/hush-macos-universal.zip" "$TMP/hush.zip"
}

if [ -n "$ZIP" ]; then
  [ -f "$ZIP" ] || die "HUSH_ZIP=$ZIP does not exist"
  say "installing from $ZIP"
  cp "$ZIP" "$TMP/hush.zip"
elif [ "$FROM_SOURCE" = 1 ]; then
  build_from_source
elif ! download_release; then
  say "could not download a prebuilt release (none published yet, wrong --version, or no network)."
  say "falling back to building from source."
  build_from_source
fi

mkdir -p "$TMP/unpacked"
ditto -x -k "$TMP/hush.zip" "$TMP/unpacked" || die "could not unpack the release zip"
NEW_APP=$TMP/unpacked/Hush.app
[ -x "$NEW_APP/Contents/MacOS/hush" ] || die "release zip does not contain Hush.app with the hush CLI"
xattr -dr com.apple.quarantine "$NEW_APP" 2>/dev/null || true

mkdir -p "$BIN_DIR"
# rm first: cp onto an existing symlink would write through it into the old app.
rm -f "$CLI"

if [ "$CLI_ONLY" = 1 ]; then
  cp "$NEW_APP/Contents/MacOS/hush" "$CLI"
  chmod 755 "$CLI"
  say "installed CLI to $CLI"
else
  WAS_RUNNING=0
  if pgrep -x HushBar >/dev/null 2>&1; then
    WAS_RUNNING=1
    pkill -x HushBar 2>/dev/null || true
    sleep 1
  fi
  mkdir -p "$APP_DIR"
  rm -rf "$APP"
  ditto "$NEW_APP" "$APP"
  ln -s "$APP/Contents/MacOS/hush" "$CLI"
  say "installed $APP"
  say "linked CLI $CLI -> $APP/Contents/MacOS/hush"
  if [ "$WAS_RUNNING" = 1 ]; then say "stopped the running Hush app for the upgrade"; fi
fi

"$CLI" version >/dev/null 2>&1 || die "installed $CLI but it does not run"

ON_PATH=0
case ":$PATH:" in *":$BIN_DIR:"*) ON_PATH=1 ;; esac

if [ "$CLI_ONLY" != 1 ] && [ "$NO_LAUNCH" != 1 ]; then
  open "$APP" && say "launched Hush (look for it in the menu bar)"
fi

say "$("$CLI" version 2>/dev/null)"
echo
echo "---- hush doctor ----"
"$CLI" doctor || true
echo "---------------------"
echo

if [ "$ON_PATH" = 0 ]; then
  case ${SHELL:-} in
    */bash) RC="$HOME/.bash_profile" ;;
    */fish) RC="" ;;
    *) RC="$HOME/.zshrc" ;;
  esac
  say "$BIN_DIR is not on your PATH. Add it with:"
  if [ -n "$RC" ]; then
    echo "  echo 'export PATH=\"$BIN_DIR:\$PATH\"' >> $RC && export PATH=\"$BIN_DIR:\$PATH\""
  else
    echo "  fish_add_path $BIN_DIR"
  fi
  echo
fi

echo "Next steps:"
echo "  hush doctor            see what is causing prompts on this Mac"
echo "  hush fix chrome        trust installed Chrome for Testing builds (after doctor)"
echo "  hush signing setup     keep privacy grants across rebuilds"
echo "  hush cargo install-runner   auto-sign binaries built by cargo"
echo "Docs: https://github.com/$REPO"
