#!/bin/bash
# Reports which ways of granting a new build access to a keychain item work on this macOS.
set -u
cd "$(dirname "$0")/.." || exit 1
HUSH="${HUSH:-$PWD/dist/hush}"
KC="$HOME/Library/Keychains/hush-diag.keychain-db"
PW=hush-diag
S="Hush Diag Storage"
W="${TMPDIR:-/tmp}/hush-diag"

security delete-keychain "$KC" 2>/dev/null
rm -rf "$W"; mkdir -p "$W"
clang -O -framework Security sim/fakebrowser.c -o "$W/base" || exit 1
security create-keychain -p "$PW" "$KC"
security unlock-keychain -p "$PW" "$KC"
security set-keychain-settings "$KC"
for b in owner a b; do cp "$W/base" "$W/$b"; codesign -f -s - --identifier "dev.hush.diag.$b" "$W/$b" 2>/dev/null; done
"$W/owner" "$KC" "$S" create >/dev/null
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
probe() { "$W/$1" "$KC" "$S" probe >/dev/null 2>&1; echo $?; }

echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)) $(uname -m), session: $(launchctl managername 2>/dev/null)"
echo "keychain format: $(security show-keychain-info "$KC" 2>&1 | head -1)"
echo "owner reads silently: $([ "$(probe owner)" = 0 ] && echo yes || echo NO)"
echo "stranger before any change: $([ "$(probe a)" = 3 ] && echo prompts || echo "unexpected rc $(probe a)")"

out=$(security set-generic-password-partition-list -S "cdhash:$(cdhash "$W/owner"),cdhash:$(cdhash "$W/a")" -s "$S" -a Sim -k "$PW" "$KC" 2>&1 >/dev/null)
echo "apple security set-generic-password-partition-list: rc=$? ${out:+($out)}"

out=$(printf '%s\n' "$PW" | HUSH_KEYCHAIN="$KC" "$HUSH" fix keychain --service "$S" --app "$W/b" --password-stdin --yes --json 2>/dev/null | tail -1)
echo "hush fix keychain: $out"
echo "fixed build reads silently: $([ "$(probe b)" = 0 ] && echo yes || echo NO)"

security delete-keychain "$KC"; rm -rf "$W"
grep -l "hush-diag.keychain-db" "$HOME/Library/Application Support/hush/backups/"* 2>/dev/null | while read -r f; do rm -f "$f"; done
