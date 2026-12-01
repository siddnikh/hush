# hush

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh
```

Universal binary (Apple silicon and Intel), macOS 13+, no sudo. Installs `Hush.app` to `~/Applications` and the `hush` CLI to `~/.local/bin`.

You start a Puppeteer script or an agent's browser, switch to your editor, and macOS yanks focus to ask whether "Google Chrome for Testing" may use "Chromium Safe Storage" in your keychain, again, for the fortieth time. hush fixes the cause of those prompts so they stop appearing, instead of making you click "Always Allow" on something that forgets it after the next update.

## What it fixes

| Prompt | Why it keeps coming back | What hush does |
| --- | --- | --- |
| Keychain "wants to use your confidential information" from Chrome for Testing / Chromium | Chrome for Testing builds are ad-hoc signed, and the "Chromium Safe Storage" item only trusts the exact builds already allowed. Each new browser download is a stranger. | `hush doctor` first tells you which launcher is reaching the real keychain: the permanent, zero-risk fix is launching with `--use-mock-keychain` (Puppeteer and Playwright do by default; tools that drop default args don't). Otherwise `hush fix chrome` adds only your installed builds to that item's access list. A newly downloaded build needs `hush fix chrome` again. |
| Same keychain prompt for your own Rust or Swift binaries | Every `cargo build` is a new ad-hoc signature, and macOS keychains trust exact builds. | `hush fix keychain --service <item> --app <binary>` trusts a specific build. To make keychain access survive rebuilds you need an Apple-issued certificate (a free Apple Development certificate from Xcode works): `hush cargo install-runner --identity "Apple Development: ..."`. A self-signed certificate is not enough for the keychain. |
| Privacy prompts (Accessibility, Screen Recording, Files and Folders) after every rebuild | macOS ties the grant to the binary's code signature, which changes every build. | `hush signing setup` creates a local "Hush Local Signing" certificate, and `hush sign` / the cargo runner sign builds with it and a stable identifier, so the signature's requirement stays the same across rebuilds. |
| Gatekeeper "cannot be opened because it is from an unidentified developer" | The file carries the `com.apple.quarantine` attribute from its download. | `hush unquarantine <path>` shows where the file came from, then removes the attribute. |

The `Hush` menu bar app watches for prompts that still slip through and offers the matching one-click fix, so the next one does not happen.

hush prevents prompts. It cannot dismiss or hide a system dialog that is already on screen (see the FAQ).

## Usage

```sh
hush doctor                       # what on this Mac is likely to prompt, and the fix for each
hush fix chrome                   # trust installed Chrome for Testing builds (asks for your login password)
hush fix keychain --service "My Service" --app ./target/debug/mytool   # same, for any item and app
hush undo                         # list backups; hush undo <id> reverts exactly one fix
hush signing setup                # create the local signing certificate (once)
hush sign target/debug/mytool     # sign binaries with it
hush cargo install-runner         # make `cargo run` / `cargo test` sign automatically
hush unquarantine ~/Downloads/SomeTool.app
hush version
```

Every command accepts `--json` for machine-readable output and `--yes` to skip confirmations. Commands that change something also accept `--dry-run`, which prints the exact change and does nothing.

## For AI agents

Install without opening the menu bar app, and without any prompt:

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh -s -- --cli-only --no-launch
export PATH="$HOME/.local/bin:$PATH"
```

Then:

```sh
hush doctor --json                                   # diagnose; read the suggested fixes
printf '%s' "$LOGIN_PASSWORD" | hush fix chrome --password-stdin --yes --json
hush signing setup --yes --json
hush cargo install-runner --yes --json
hush unquarantine --yes --json /path/to/App.app
```

`fix chrome` and `fix keychain` change keychain access and need the user's login keychain password. Ask the user before running them, and pass the password on stdin, never as an argument. Without a password they fail with a clear error; hush never pops a macOS dialog for it. Prefer the `--use-mock-keychain` route when `hush doctor` names the launcher, because it changes nothing in the keychain. For a summary aimed at agents, see [`llms.txt`](llms.txt).

The installer is non-interactive and idempotent; re-running it upgrades. Flags and their environment equivalents: `--cli-only` (`HUSH_CLI_ONLY=1`), `--no-launch` (`HUSH_NO_LAUNCH=1`), `--version v0.1.0` (`HUSH_VERSION=v0.1.0`), `--from-source` (`HUSH_FROM_SOURCE=1`). Install locations can be changed with `HUSH_PREFIX`, `HUSH_APP_DIR` and `HUSH_BIN_DIR`.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/uninstall.sh | sh
```

This quits the app, removes the cargo runner, `Hush.app` and the CLI. It leaves keychain access changes and the signing certificate in place, and prints the command to delete the certificate.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/siddnikh/hush && cd hush
sh scripts/build.sh      # universal dist/hush and dist/HushBar
sh scripts/bundle.sh     # also dist/Hush.app and the release zip/tarball
```

The build uses plain `swiftc` rather than SwiftPM, because SwiftPM fails to load its manifest on some Command Line Tools installs. If no release has been published, `install.sh` falls back to this automatically.

## Testing

`sim/simulate-keychain.sh stress [N]` reproduces the Chrome for Testing problem against a throwaway keychain: a fake browser stores a secret, then N re-signed "updates" each try to read it. It checks that every update would prompt, that `hush fix keychain` makes it silent without changing the secret, that trust stays limited to the fixed builds, that wrong passwords and dry runs change nothing, that undo works, and that 16 concurrent fixes don't lose each other's changes. No dialogs appear. `sim/simulate-keychain.sh live` shows one real keychain dialog so you can watch the menu bar app catch it. `sim/simulate-keychain.sh teardown` removes everything.

## FAQ

**Why can't it just hide the dialog?** Keychain and privacy prompts are drawn by system processes (`SecurityAgent`, `tccd`) that ordinary apps are deliberately not allowed to dismiss or click; anything that could would be malware's best friend. So hush works one step earlier: it changes the conditions that make macOS ask. A dialog already on screen still needs your answer.

**Is it safe? What does `fix chrome` change?** It adds the specific Chrome for Testing builds installed on your Mac to the access list and partition list of one keychain item, "Chromium Safe Storage" (the key Chromium uses to encrypt its local cookies). It does not open the item to all apps, and it never reads, copies or deletes the secret. It shows the exact change and asks before applying it, backs up the previous access list, and `hush undo <id>` removes exactly what it added. macOS requires your login keychain password to edit an item's access list, which is why it asks.

**Why not just "Allow all applications"?** It would let any program on your Mac decrypt that browser's sessions, and on modern macOS it doesn't even work: login keychain items also carry a partition list that ad-hoc signed apps must match exactly. hush deliberately doesn't offer it.

**Why does a new Chrome for Testing version prompt again?** Its builds are ad-hoc signed, so each one is a new identity and no keychain setting can trust future builds safely. That's why `hush doctor` recommends `--use-mock-keychain` on the launcher as the real fix.

**What does `signing setup` create?** A self-signed certificate named "Hush Local Signing", trusted for code signing on your Mac only. It stabilizes privacy (TCC) grants across rebuilds. It does not stabilize keychain access; only Apple-issued certificates can.

**Why no notarization?** Notarization needs a paid Apple Developer ID, which this project does not have. The app is ad-hoc signed. Files fetched with `curl` do not get the quarantine attribute, so the installer does not trigger Gatekeeper; it also strips the attribute defensively. If you download the zip with a browser instead, run `xattr -dr com.apple.quarantine ~/Applications/Hush.app` or right-click the app and choose Open.

## License

MIT. See [LICENSE](LICENSE).
