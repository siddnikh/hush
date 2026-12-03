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

clang -O -framework Security -framework CoreFoundation sim/acl-variants.c -o "$W/variants" || exit 1
v() { echo "variant $1: $("$W/variants" "$KC" "$PW" "$S" "$@" 2>&1 | tail -1)"; }
v noop
v noop-unlock
cp "$W/base" "$W/c"; codesign -f -s - --identifier dev.hush.diag.c "$W/c" 2>/dev/null
v acl "$W/c"
echo "  c after acl-only edit: $([ "$(probe c)" = 0 ] && echo silent || echo prompts)"
parts=$(security dump-keychain -a "$KC" 2>/dev/null | sed -n 's/^ *description: \(.*cdhash:.*\)$/\1/p' | head -1 | tr -d ' ')
security set-generic-password-partition-list -S "$parts,cdhash:$(cdhash "$W/c")" -s "$S" -a Sim -k "$PW" "$KC" >/dev/null 2>&1
echo "  c after apple partition-list too (rc=$?): $([ "$(probe c)" = 0 ] && echo silent || echo prompts)"
cp "$W/base" "$W/d"; codesign -f -s - --identifier dev.hush.diag.d "$W/d" 2>/dev/null
parts=$(security dump-keychain -a "$KC" 2>/dev/null | sed -n 's/^ *description: \(.*cdhash:.*\)$/\1/p' | head -1 | tr -d ' ')
security set-generic-password-partition-list -S "$parts,cdhash:$(cdhash "$W/d")" -s "$S" -a Sim -k "$PW" "$KC" >/dev/null 2>&1
echo "  d after apple partition-list only (rc=$?): $([ "$(probe d)" = 0 ] && echo silent || echo prompts)"

S2="Hush Diag Recreated"
cp "$W/base" "$W/e"; codesign -f -s - --identifier dev.hush.diag.e "$W/e" 2>/dev/null
security add-generic-password -s "$S2" -a Sim -w "recreated-secret" -T "$W/e" "$KC" >/dev/null 2>&1
echo "recreate with -T: add rc=$?"
security set-generic-password-partition-list -S "apple-tool:,apple:,cdhash:$(cdhash "$W/e")" -s "$S2" -a Sim -k "$PW" "$KC" >/dev/null 2>&1
echo "  partition rc=$?"
got=$("$W/e" "$KC" "$S2" probe 2>/dev/null)
echo "  e reads recreated item silently: $([ "$got" = recreated-secret ] && echo yes || echo "NO ($got)")"

security delete-keychain "$KC"; rm -rf "$W"
grep -l "hush-diag.keychain-db" "$HOME/Library/Application Support/hush/backups/"* 2>/dev/null | while read -r f; do rm -f "$f"; done
