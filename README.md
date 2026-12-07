<p align="center"><img src="assets/icon-256.png" width="128" alt="hush icon"></p>

# hush

Stop macOS from interrupting you with the same permission prompts over and over.

You start a Puppeteer script, a Playwright test or an AI agent's browser, switch back to your editor, and macOS steals focus to ask:

> "Google Chrome for Testing" wants to use your confidential information stored in "Chromium Safe Storage" in your keychain.

You click "Always Allow". It comes back with the next browser download. The same thing happens with your own Rust or Swift dev builds: every rebuild re-asks for keychain access, Accessibility or Screen Recording, because macOS treats each new build as a different app.

hush fixes the cause so those prompts stop appearing. It is a command-line tool plus an optional menu bar app.

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh
hush doctor
```

No sudo. Works on Apple silicon and Intel. Installs `Hush.app` to `~/Applications` and the `hush` command to `~/.local/bin`. Check [Compatibility](#compatibility) first if you are on macOS 26.

## What it fixes

**Chrome for Testing keychain prompts (Puppeteer, Playwright, agent browsers).** Chrome for Testing is signed without a developer certificate (Apple calls this "ad-hoc" signing), so macOS sees every downloaded version as a brand-new app, and your "Always Allow" only applied to the old one.
- Best fix: launch the browser with `--use-mock-keychain`, which keeps test browsers out of your real keychain entirely. Puppeteer and Playwright pass it by default, but tools that override the default arguments drop it. `hush doctor` tells you which launcher is reaching your real keychain.
- Otherwise: `hush fix chrome` adds the Chrome for Testing builds installed right now to the allow list of that one keychain item. A newly downloaded version needs `hush fix chrome` again.

**Keychain prompts for your own Rust or Swift builds.** Every `cargo build` produces a new ad-hoc signature, so the keychain sees a stranger.
- `hush fix keychain --service <item> --app <binary>` allows one specific build.
- To make keychain access survive rebuilds you need a certificate issued by Apple. A free "Apple Development" certificate from Xcode works: `hush cargo install-runner --identity "Apple Development: ..."`. A self-signed certificate is not enough for the keychain.

**Privacy prompts (Accessibility, Screen Recording, Files and Folders) after every rebuild.** macOS ties these grants to the app's code signature, which changes on every build.
- `hush signing setup` creates a local signing certificate once. `hush sign`, or the cargo runner from `hush cargo install-runner`, then signs each build with it and a fixed identifier, so macOS recognizes the rebuild as the same app.

**Gatekeeper's "cannot be opened because it is from an unidentified developer".** The downloaded file carries a quarantine flag.
- `hush unquarantine <path>` shows where the file came from, then removes the flag.

The menu bar app watches for prompts that still get through and offers the matching one-click fix, so the next one does not happen.

hush prevents future prompts. It cannot dismiss or click a dialog that is already on screen (see the [FAQ](#faq)).

## Compatibility

The keychain fixes (`hush fix chrome` and `hush fix keychain`) depend on what macOS allows:

| macOS | Keychain fixes |
| --- | --- |
| 13 | Untested |
| 14.5 (Apple silicon) | Works |
| 15.7.9 (Intel), 15.8.2 (Apple silicon) | Works |
| 26.0 to 26.3 | Untested |
| 26.6.1 (Intel), 26.7.2 (Apple silicon) | Does not work |
| 27 | Untested |

Since macOS 26.4, Apple blocks programs from adding an app to an existing keychain item's allow list, even when given the correct password. Apple describes this as part of a [security hardening effort](https://developer.apple.com/forums/thread/821894). On those versions hush detects the refusal and changes nothing.

Everything else works on every version: `hush doctor`, the `--use-mock-keychain` fix (the best fix for test browsers anyway), `hush unquarantine`, `hush sign` and the cargo runner for privacy prompts, and the menu bar app.

## Usage

```sh
hush doctor                       # what on this Mac is likely to prompt, and the fix for each
hush fix chrome                   # allow installed Chrome for Testing builds (asks for your login password)
hush fix keychain --service "My Service" --app ./target/debug/mytool   # same, for any keychain item and app
hush undo                         # list backups; hush undo <id> reverts exactly one fix
hush signing setup                # create the local signing certificate (once)
hush sign target/debug/mytool     # sign a binary with it
hush cargo install-runner         # make `cargo run` / `cargo test` sign automatically
hush cargo uninstall-runner       # undo that
hush unquarantine ~/Downloads/SomeTool.app
hush version
```

Every command accepts `--json` for machine-readable output and `--yes` to skip confirmations. `fix`, `undo`, `cargo` and `unquarantine` also accept `--dry-run`, which prints the exact change and does nothing.

## For AI agents

Install the CLI only, without opening the menu bar app and without any prompt:

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh -s -- --cli-only --no-launch
export PATH="$HOME/.local/bin:$PATH"
```

Then:

```sh
hush doctor --json                                   # diagnose; read the suggested fixes
printf '%s\n' "$LOGIN_PASSWORD" | hush fix chrome --password-stdin --yes --json
hush signing setup --yes --json
hush cargo install-runner --yes --json
hush unquarantine --yes --json /path/to/App.app
```

Rules for agents:
- Run `hush doctor --json` first. If it names a launcher that reaches the real keychain, add `--use-mock-keychain` to that launcher's Chrome arguments. This changes nothing in the keychain and works on every macOS version.
- `fix chrome` and `fix keychain` change keychain access and need the user's login keychain password. Ask the user before running them, and pass the password on stdin, never as a command-line argument. Without a password they fail with a clear error; hush never opens a macOS dialog to ask for it.
- On macOS 26.4 and later the keychain fixes are refused by macOS and exit non-zero without changing anything. Fall back to `--use-mock-keychain`.
- `hush signing setup` shows one macOS authentication dialog to trust the certificate. Pass `--no-trust` to skip it.

There is also a summary for agents in [`llms.txt`](llms.txt).

The installer never prompts and is safe to re-run; re-running it upgrades. Flags and their environment variable equivalents: `--cli-only` (`HUSH_CLI_ONLY=1`), `--no-launch` (`HUSH_NO_LAUNCH=1`), `--version v0.1.0` (`HUSH_VERSION=v0.1.0`), `--from-source` (`HUSH_FROM_SOURCE=1`). Change install locations with `HUSH_PREFIX`, `HUSH_APP_DIR` and `HUSH_BIN_DIR`.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/uninstall.sh | sh
```

This quits the app and removes the cargo runner, `Hush.app` and the CLI. It leaves keychain access changes and the signing certificate in place, and prints the command to delete the certificate.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/siddnikh/hush && cd hush
sh scripts/build.sh      # universal dist/hush and dist/HushBar
sh scripts/bundle.sh     # also dist/Hush.app and the release zip/tarball
```

The build uses plain `swiftc` rather than Swift Package Manager, which fails to load its manifest on some Command Line Tools installs. If no release has been published, `install.sh` falls back to building from source automatically.

## Testing

`sim/simulate-keychain.sh stress [N]` reproduces the Chrome for Testing problem in a throwaway keychain, without showing any dialogs. A fake browser stores a secret, then N re-signed "updates" each try to read it. The script checks that:
- every update would prompt, and `hush fix keychain` makes it silent without changing the secret;
- access stays limited to the fixed builds;
- wrong passwords and dry runs change nothing, and undo works;
- 16 fixes running at once don't lose each other's changes.

`sim/simulate-keychain.sh live` shows one real keychain dialog so you can watch the menu bar app catch it. `sim/simulate-keychain.sh teardown` removes everything.

## FAQ

**Why can't it just hide the dialog?** Keychain and privacy prompts are drawn by system processes that ordinary apps are deliberately not allowed to dismiss or click. Anything that could would be malware's best friend. So hush works one step earlier and changes the conditions that make macOS ask. A dialog already on screen still needs your answer.

**Is it safe? What does `fix chrome` change?** It touches one keychain item, "Chromium Safe Storage" (the key Chromium uses to encrypt its local cookies). It adds the specific Chrome for Testing builds on your Mac to that item's two allow lists: the classic access list, and the "partition list" that newer macOS also checks for login keychain items. It does not open the item to all apps, and it never reads, copies or deletes the secret. It shows the exact change and asks before applying it, backs up the previous state, and `hush undo <id>` removes exactly what it added. macOS requires your login keychain password to edit these lists, which is why it asks.

**Why not just "Allow all applications"?** It would let any program on your Mac decrypt that browser's sessions. It also doesn't work on modern macOS, because ad-hoc signed apps must still match the partition list exactly. hush deliberately doesn't offer it.

**Why does a new Chrome for Testing version prompt again?** Each version is ad-hoc signed, so it is a new identity, and no keychain setting can safely trust future builds. That's why `hush doctor` recommends `--use-mock-keychain` as the real fix.

**What does `signing setup` create?** A self-signed certificate named "Hush Local Signing", trusted for code signing on your Mac only. It keeps privacy grants (Accessibility, Screen Recording and so on) working across rebuilds. It does not keep keychain access across rebuilds; only certificates issued by Apple can.

**Why isn't the app notarized?** Notarization needs a paid Apple Developer ID, which this project does not have, so the app is ad-hoc signed. Files fetched with `curl` don't get the quarantine flag, so the installer doesn't trigger Gatekeeper, and it also strips the flag just in case. If you download the zip with a browser instead, run `xattr -dr com.apple.quarantine ~/Applications/Hush.app` or right-click the app and choose Open.

## License

MIT. See [LICENSE](LICENSE).
