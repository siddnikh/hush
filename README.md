<p align="center">
  <img src="assets/icon-256.png" width="128" alt="hush icon">
</p>

<h1 align="center">hush</h1>

<p align="center"><strong>Stop macOS prompts from stealing your focus.</strong></p>

<p align="center">
  <a href="https://github.com/siddnikh/hush/releases/latest"><img src="https://img.shields.io/github/v/release/siddnikh/hush" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/siddnikh/hush" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-lightgrey" alt="Apple silicon and Intel">
</p>

You start a Puppeteer script, a Playwright test or an AI agent's browser, switch back to your editor, and this pops up:

> "Google Chrome for Testing" wants to use your confidential information stored in "Chromium Safe Storage" in your keychain.

Your own Rust and Swift dev builds do the same thing: every rebuild re-asks for keychain access, Accessibility or Screen Recording. Downloaded tools get "cannot be opened because it is from an unidentified developer".

Clicking "Always Allow" doesn't stick, because macOS treats every new build as a new app. hush fixes the cause, so the next prompt never shows up.

<p align="center">
  <img src="assets/screenshot-menu.png" width="380" alt="The hush menu bar app showing recent prompts and one-click fixes">
</p>

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh
hush doctor
```

No sudo. Installs `~/Applications/Hush.app` (menu bar app) and `~/.local/bin/hush` (CLI), as one universal binary for Apple silicon and Intel. The app isn't notarized, but files downloaded with `curl` carry no quarantine flag, so Gatekeeper doesn't complain. On macOS 26.4 or later, read [Compatibility](#compatibility) first.

## What it does

- **Menu bar app.** Catches keychain, Gatekeeper and privacy prompts, names the app that caused each one, and offers a one-click permanent fix.
- **`hush doctor`.** Finds what will prompt on your Mac and explains why.
- **Chrome for Testing keychain prompts.** The best fix is launching the browser with `--use-mock-keychain`, which keeps test browsers out of your real keychain. Puppeteer and Playwright pass it by default, and `hush doctor` detects launchers that drop it. Otherwise, `hush fix chrome` adds only the builds installed on your Mac to the "Chromium Safe Storage" item's allowed apps. It never allows all apps and never reads, copies or deletes the secret. It shows the change first, backs up the old state, and `hush undo` reverts it.
- **Rust and Swift rebuilds.** `hush signing setup` plus `hush cargo install-runner` sign each build with a stable local certificate, so privacy permissions survive rebuilds. Keeping keychain access across rebuilds needs a certificate issued by Apple, such as a free Apple Development certificate (`hush cargo install-runner --identity "Apple Development: ..."`).
- **Gatekeeper warnings.** `hush unquarantine <path>` shows where a file came from, then removes the quarantine flag.

A dialog that's already on screen can't be hidden by any app; macOS doesn't allow it. hush stops the next ones.

<details>
<summary>The in-app help window</summary>
<p align="center"><img src="assets/screenshot-help.png" width="320" alt="hush help window explaining status chips, prompt kinds and fixes"></p>
</details>

## Usage

```sh
hush doctor                       # what will prompt on this Mac, and the fix for each
hush fix chrome                   # allow installed Chrome for Testing builds (asks for your login password)
hush fix keychain --service "My Service" --app ./target/debug/mytool   # same, for any keychain item and app
hush undo                         # list backups; hush undo <id> reverts exactly one fix
hush signing setup                # create the local signing certificate (once)
hush sign target/debug/mytool     # sign a binary with it
hush cargo install-runner         # make cargo run / cargo test sign automatically
hush cargo uninstall-runner       # undo that
hush unquarantine ~/Downloads/SomeTool.app
```

Every command accepts `--json` and `--yes`. `fix`, `undo`, `cargo` and `unquarantine` also accept `--dry-run`, which prints the exact change and does nothing.

## Compatibility

The keychain fixes (`hush fix chrome`, `hush fix keychain`) depend on what macOS allows:

| macOS | Keychain fixes |
| --- | --- |
| 14.5 (Apple silicon) | Works, and used for real on a 14.5 Mac |
| 15.7.9 (Intel), 15.8.2 (Apple silicon) | Works |
| 26.4 and later (tested 26.6.1 Intel, 26.7.2 Apple silicon) | Declined |
| 13, 26.0 to 26.3, 27 | Untested |

Since macOS 26.4, Apple no longer lets apps add programs to an existing keychain item's access list ([Apple developer forums](https://developer.apple.com/forums/thread/821894)). On those versions hush explains this and changes nothing.

Everything else works on all versions: `hush doctor`, the `--use-mock-keychain` advice, the menu bar app, `hush unquarantine` and signing.

## For AI agents

Install the CLI only, silently, without opening the menu bar app:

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
- `fix chrome` and `fix keychain` change keychain access and need the user's login keychain password. Ask the user before running them, and pass the password on stdin with `--password-stdin`, never as a command-line argument. Without a password they fail with a clear error; hush never opens a macOS dialog to ask for it. Use `--dry-run` to preview.
- On macOS 26.4 and later the keychain fixes are refused by macOS and exit non-zero without changing anything. Fall back to `--use-mock-keychain`.
- `hush signing setup` shows one macOS authentication dialog to trust the certificate. Pass `--no-trust` to skip it.

There is also a summary for agents in [`llms.txt`](llms.txt).

The installer never prompts and is safe to re-run; re-running it upgrades. Flags and their environment variable equivalents: `--cli-only` (`HUSH_CLI_ONLY=1`), `--no-launch` (`HUSH_NO_LAUNCH=1`), `--version v0.1.2` (`HUSH_VERSION=v0.1.2`), `--from-source` (`HUSH_FROM_SOURCE=1`). Change install locations with `HUSH_PREFIX`, `HUSH_APP_DIR` and `HUSH_BIN_DIR`.

## Safety and privacy

- No network calls, apart from the installer downloading the release. No telemetry.
- Passwords are read only from stdin and never stored.
- Every change can be previewed with `--dry-run` and undone with `hush undo` (keychain) or `hush cargo uninstall-runner`.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/uninstall.sh | sh
```

This removes the app, the CLI and the cargo runner. Keychain access changes and the signing certificate stay; it prints the command to delete the certificate.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/siddnikh/hush && cd hush
sh scripts/build.sh      # universal dist/hush and dist/HushBar
sh scripts/bundle.sh     # also dist/Hush.app and the release zip/tarball
```

The build uses plain `swiftc`, not Swift Package Manager.

## Testing

`sim/simulate-keychain.sh stress [N]` reproduces the Chrome for Testing problem in a throwaway keychain, with no dialogs. A fake browser stores a secret, then N re-signed "updates" try to read it. It checks that the fix makes every update silent without touching the secret, that access stays limited to the fixed builds, that wrong passwords and dry runs change nothing, that undo works, and that 16 concurrent fixes don't lose each other's changes.

## Contributing

Issues and pull requests are welcome. See [AGENTS.md](AGENTS.md) for the layout and conventions (it's written for AI coding agents and humans alike).

## License

MIT. See [LICENSE](LICENSE).
