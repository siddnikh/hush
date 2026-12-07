#!/bin/bash
# Simulates the "new Chrome for Testing build asks for Chromium Safe Storage" problem
# against a throwaway keychain, and stress-tests hush's fix for it.
#
#   sim/simulate-keychain.sh stress [N]   headless: N fake browser versions, no dialogs on screen
#   sim/simulate-keychain.sh live         trigger one real keychain dialog for HushBar to catch
#   sim/simulate-keychain.sh teardown     delete the throwaway keychain, builds and backups
set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD

KC="$HOME/Library/Keychains/hush-sim.keychain-db"
KC_PW=hush-sim
SERVICE="Hush Sim Safe Storage"
WORK="${TMPDIR:-/tmp}/hush-sim"
HUSH="${HUSH:-$ROOT/dist/hush}"
BACKUPS="$HOME/Library/Application Support/hush/backups"

pass=0 fail=0
ok()   { pass=$((pass + 1)); printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  \033[31mFAIL\033[0m %s\n' "$1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (expected $3, got $2)"; fi; }

hush_kc() { HUSH_KEYCHAIN="$KC" "$HUSH" "$@"; }
fix() { printf '%s\n' "${PW:-$KC_PW}" | hush_kc fix keychain --service "$SERVICE" "$@" --password-stdin --yes --json 2>/dev/null | tail -1; }
probe() { "$WORK/$1" "$KC" "$SERVICE" probe 2>/dev/null; }
probe_rc() { probe "$1" >/dev/null; echo $?; }

# Same code, different ad-hoc signature: exactly what a new browser download looks like to the keychain.
build() {
  cp "$WORK/base" "$WORK/$1"
  codesign -f -s - --identifier "dev.hush.sim.$1" "$WORK/$1" 2>/dev/null
}

fresh() {
  [ -x "$HUSH" ] || { echo "No hush at $HUSH; run scripts/build.sh first." >&2; exit 1; }
  teardown quiet
  mkdir -p "$WORK"
  clang -O -Wall -framework Security sim/fakebrowser.c -o "$WORK/base" || exit 1
  security create-keychain -p "$KC_PW" "$KC"
  # Never let it auto-lock, or macOS shows its own unlock dialog mid-test.
  security unlock-keychain -p "$KC_PW" "$KC"
  security set-keychain-settings "$KC"
  build browser-0
  SECRET=$("$WORK/browser-0" "$KC" "$SERVICE" create)
}

newest_backup() {
  # shellcheck disable=SC2012
  ls -t "$BACKUPS" 2>/dev/null | head -1 | sed "s/\.json$//"
}

stress() {
  n=${1:-30}
  fresh
  echo "Throwaway keychain: $KC (password: $KC_PW)"
  echo "browser-0 created the secret. Simulating $n browser updates."

  if [ "$(printf '%s\n26.4\n' "$(sw_vers -productVersion)" | sort -V | head -1)" = 26.4 ]; then
    echo; echo "macOS $(sw_vers -productVersion) refuses keychain access edits; checking hush declines safely"
    build browser-1
    out=$(fix --app "$WORK/browser-1")
    if echo "$out" | grep -q '"refusedByMacOS":true'; then ok "hush refuses up front with an explanation"; else bad "refusal: $out"; fi
    check "  ...and nothing changed" "$(probe_rc browser-1)" 3
    check "  ...owner still reads" "$(probe browser-0)" "$SECRET"
    out=$(printf '%s\n' "$KC_PW" | hush_kc fix keychain --service "$SERVICE" --app "$WORK/browser-1" --password-stdin --dry-run --json 2>/dev/null | tail -1)
    if echo "$out" | grep -q '"dryRun":true'; then ok "--dry-run still shows the plan"; else bad "dry run: $out"; fi
    echo; echo "Result: $pass passed, $fail failed"
    [ "$fail" = 0 ]; return
  fi

  echo; echo "1. Each update prompts, hush fixes it, the secret survives"
  start=$(date +%s)
  for i in $(seq 1 "$n"); do
    b="browser-$i"; build "$b"
    before=$(probe_rc "$b")
    out=$(fix --app "$WORK/$b")
    after=$(probe "$b")
    if [ "$before" = 3 ] && echo "$out" | grep -q '"ok":true' && [ "$after" = "$SECRET" ]; then :; else
      bad "$b: before=$before after=${after:-<none>} fix=$out"; fi
  done
  elapsed=$(( $(date +%s) - start ))
  [ "$fail" = 0 ] && ok "$n/$n updates: prompted before, silent after, secret unchanged (${elapsed}s total)"

  echo; echo "2. Trust stays narrow"
  check "owner build still reads silently" "$(probe browser-0)" "$SECRET"
  for i in $(seq 1 "$n"); do [ "$(probe "browser-$i")" = "$SECRET" ] || bad "browser-$i lost access after later fixes"; done
  ok "all $n fixed builds still have access after $n successive edits"
  build stranger
  check "an unfixed new build still prompts" "$(probe_rc stranger)" 3
  check "a different keychain item is untouched (no such access granted)" \
    "$("$WORK/stranger" "$KC" "Some Other Item" probe >/dev/null 2>&1; echo $?)" 2

  echo; echo "3. Safety rails"
  build wrongpw
  out=$(PW=not-the-password fix --app "$WORK/wrongpw")
  if echo "$out" | grep -q '"ok":false'; then ok "wrong keychain password is rejected"; else bad "wrong password: $out"; fi
  check "  ...and nothing changed" "$(probe_rc wrongpw)" 3
  out=$(printf '%s\n' "$KC_PW" | hush_kc fix keychain --service "$SERVICE" --app "$WORK/wrongpw" --password-stdin --dry-run --json 2>/dev/null | tail -1)
  if echo "$out" | grep -q '"dryRun":true'; then ok "--dry-run reports a plan"; else bad "dry run: $out"; fi
  check "  ...and changes nothing" "$(probe_rc wrongpw)" 3
  out=$(fix --app "$WORK/browser-1")
  if echo "$out" | grep -q '"changed":false'; then ok "re-fixing an already trusted build is a no-op"; else bad "idempotency: $out"; fi
  out=$(printf '\n' | hush_kc fix keychain --service "$SERVICE" --app "$WORK/wrongpw" --password-stdin --yes --json 2>/dev/null | tail -1)
  if echo "$out" | grep -q '"ok":false'; then ok "empty password is rejected"; else bad "empty password: $out"; fi
  out=$(fix --app "$WORK/does-not-exist")
  if echo "$out" | grep -q '"ok":false'; then ok "missing app path is rejected"; else bad "missing app: $out"; fi

  echo; echo "4. Undo"
  build undoable
  fix --app "$WORK/undoable" >/dev/null
  check "undoable build reads after fix" "$(probe undoable)" "$SECRET"
  id=$(newest_backup)
  out=$(printf '%s\n' "$KC_PW" | hush_kc undo "$id" --password-stdin --yes --json 2>/dev/null | tail -1)
  if echo "$out" | grep -q '"ok":true'; then ok "hush undo $id"; else bad "undo: $out"; fi
  check "  ...undone build prompts again" "$(probe_rc undoable)" 3
  check "  ...owner unaffected" "$(probe browser-0)" "$SECRET"
  check "  ...earlier fixes unaffected" "$(probe browser-1)" "$SECRET"

  echo; echo "5. One call, many builds"
  apps=()
  for i in $(seq 1 10); do build "batch-$i"; apps+=(--app "$WORK/batch-$i"); done
  out=$(fix "${apps[@]}")
  if echo "$out" | grep -q '"ok":true'; then ok "fix with 10 --app arguments"; else bad "batch: $out"; fi
  miss=0; for i in $(seq 1 10); do [ "$(probe "batch-$i")" = "$SECRET" ] || miss=$((miss + 1)); done
  check "  ...all 10 read silently" "$miss" 0

  P=16
  echo; echo "6. Concurrent fixes ($P at once, like several tools updating together)"
  for i in $(seq 1 $P); do build "par-$i"; done
  for i in $(seq 1 $P); do fix --app "$WORK/par-$i" > "$WORK/par-$i.out" & done
  wait
  reported=0 works=0
  for i in $(seq 1 $P); do
    grep -q '"ok":true' "$WORK/par-$i.out" && reported=$((reported + 1))
    [ "$(probe "par-$i")" = "$SECRET" ] && works=$((works + 1))
  done
  echo "     $reported/$P reported success, $works/$P actually read silently"
  if [ "$reported" = "$works" ]; then ok "no fix reported success without taking effect"
  else bad "$((reported - works)) fix(es) said ok but were lost (read-modify-write race)"; fi
  check "every concurrent fix took effect" "$works" "$P"
  ids=$(cat "$WORK"/par-*.out | grep -o '"backup":"[^"]*"' | sort -u | wc -l | tr -d ' ')
  check "each concurrent fix got its own backup" "$ids" "$P"
  check "earlier fixes survived the concurrent edits" "$(probe "browser-$n")" "$SECRET"

  echo; echo "7. Doctor stays dialog-free and the secret never changed"
  hush_kc doctor --json >/dev/null 2>&1; check "doctor exits 0" "$?" 0
  check "secret is still the original" "$(probe browser-0)" "$SECRET"

  echo; echo "Result: $pass passed, $fail failed"
  echo "Keychain left in place for inspection: security dump-keychain -a \"$KC\". Clean up with: $0 teardown"
  [ "$fail" = 0 ]
}

live() {
  fresh
  build "Sim Browser 2"
  pkill -x HushBar 2>/dev/null
  HUSH_KEYCHAIN="$KC" HUSH_CLI="$HUSH" "$ROOT/dist/HushBar" >/dev/null 2>&1 &
  sleep 2
  cat <<EOF
HushBar is running against the throwaway keychain (menu bar: bell with a slash).

In 3 seconds "Sim Browser 2" will ask for "$SERVICE", like a freshly
downloaded Chrome for Testing does. A real macOS dialog will appear.
  1. Click Deny. HushBar should list the prompt under Recent prompts with a Fix button.
  2. Click Fix, enter the throwaway keychain password: $KC_PW
  3. Run this to confirm it no longer prompts:
       "$WORK/Sim Browser 2" "$KC" "$SERVICE" read
EOF
  sleep 3
  "$WORK/Sim Browser 2" "$KC" "$SERVICE" read
}

teardown() {
  pkill -x HushBar 2>/dev/null
  security delete-keychain "$KC" 2>/dev/null
  rm -rf "$WORK"
  # Backups whose item lives in the throwaway keychain.
  if [ -d "$BACKUPS" ]; then grep -l "hush-sim.keychain-db" "$BACKUPS"/* 2>/dev/null | while read -r f; do rm -rf "$f"; done; fi
  [ "${1:-}" = quiet ] || echo "Removed the throwaway keychain, fake builds and their hush backups."
}

case "${1:-}" in
  stress) stress "${2:-30}" ;;
  live) live ;;
  teardown) teardown ;;
  *) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
