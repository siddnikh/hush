<p align="center">
  <img src="assets/icon-256.png" width="128" alt="hush icon">
</p>

<h1 align="center">hush</h1>

<p align="center"><strong>Stop macOS keychain, Gatekeeper and privacy prompts from interrupting your dev work.</strong><br>
A menu bar app and CLI that fixes the cause, so the same prompt doesn't come back after every rebuild or test run.</p>

<p align="center">
  <a href="https://github.com/siddnikh/hush/releases/latest"><img src="https://img.shields.io/github/v/release/siddnikh/hush" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/siddnikh/hush" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20%C2%B7%20Apple%20silicon%20%2B%20Intel-blue" alt="macOS 13+, Apple silicon and Intel">
</p>

<p align="center">
  <img src="assets/screenshot-menu.png" width="380" alt="The hush menu bar app listing caught prompts with one-click fixes">
  <br><sub>The menu bar app, rendered from its own views with sample prompts.</sub>
</p>

## Quickstart

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/install.sh | sh
hush doctor          # what will prompt on this Mac, and the fix for each
hush fix chrome --dry-run   # preview a fix before applying it
```

No sudo. Installs `~/Applications/Hush.app` (menu bar app) and `~/.local/bin/hush` (CLI). Every fix can be previewed with `--dry-run` first. Read [What hush changes on your Mac](#what-hush-changes-on-your-mac) before applying one.

> **macOS 26.4 and later:** Apple no longer lets apps add programs to an existing keychain item's access list, so `hush fix chrome` and `hush fix keychain` are refused and change nothing. Everything else works. See [Compatibility](#compatibility).

**Status:** v0.1.2, early. Keychain fixes are tested only on the macOS versions listed under Compatibility.

## The problem

You start a Puppeteer script, a Playwright test or an AI agent's browser, switch back to your editor, and this pops up:

> "Google Chrome for Testing" wants to use your confidential information stored in "Chromium Safe Storage" in your keychain.

Your own Rust and Swift dev builds do the same thing: every rebuild re-asks for keychain access, Accessibility or Screen Recording. Downloaded tools get "cannot be opened because it is from an unidentified developer".

Clicking "Always Allow" doesn't stick, because macOS treats every new build as a new app. hush fixes the cause, so the next prompt doesn't show up. A dialog that's already on screen can't be hidden by any app; hush stops the next ones.

## What it does

- **Menu bar app.** Catches keychain, Gatekeeper and privacy prompts, names the app that caused each one, and offers a one-click fix.
- **`hush doctor`.** Finds what will prompt on your Mac and explains why. Changes nothing.
- **Chrome for Testing keychain prompts.** The best fix changes nothing in your keychain: launch the browser with `--use-mock-keychain`. Puppeteer and Playwright pass it by default, and `hush doctor` detects launchers that drop it. Otherwise `hush fix chrome` adds only the builds installed on your Mac to the "Chromium Safe Storage" item's allowed apps.
- **Rust and Swift rebuilds.** `hush signing setup` plus `hush cargo install-runner` sign each build with a stable local certificate, so privacy permissions survive rebuilds. Keeping keychain access across rebuilds needs a certificate issued by Apple, such as a free Apple Development certificate (`hush cargo install-runner --identity "Apple Development: ..."`).
- **Gatekeeper warnings.** `hush unquarantine <path>` shows where a file came from, then removes the quarantine flag.

<details>
<summary>The in-app help window</summary>
<p align="center"><img src="assets/screenshot-help.png" width="320" alt="hush help window explaining status chips, prompt kinds and fixes"></p>
</details>

## What hush changes on your Mac

hush only acts when you run a command (or click Fix in the menu bar app, which runs the same CLI). `hush doctor` and the menu bar app's watching are read-only.

| Command | What it changes | Needs | How to reverse it |
| --- | --- | --- | --- |
| `hush fix chrome`, `hush fix keychain` | Adds the named programs to one keychain item's access list and partition list (`cdhash:` for ad-hoc signed builds, `teamid:` for Apple-signed ones). Never "allow all apps"; never reads, copies or deletes the secret. Saves a backup to `~/Library/Application Support/hush/backups/`. | Your login keychain password (typed in the terminal or via `--password-stdin`; never stored, never shown as a macOS dialog) | `hush undo <id>` removes exactly what that fix added |
| `hush signing setup` | Creates a self-signed code-signing certificate, "Hush Local Signing", in your login keychain, usable by `/usr/bin/codesign`. With your password it also lets codesign use the key without a dialog. Unless you pass `--no-trust`, marks the certificate as trusted for code signing in your user trust settings. | One macOS authentication dialog to trust the certificate | No undo command. `security delete-certificate -c "Hush Local Signing" ~/Library/Keychains/login.keychain-db` |
| `hush sign <path>` | Re-signs the given binary with that certificate and a stable identifier. | Nothing | Re-sign or rebuild the binary |
| `hush cargo install-runner` | Adds a `runner = [...]` line for `aarch64-apple-darwin` and `x86_64-apple-darwin` to `~/.cargo/config.toml` (or `~/.cargo/config` if that legacy file exists). Refuses to replace another runner without `--force`. | Nothing | `hush cargo uninstall-runner` |
| `hush unquarantine <path>` | Removes the `com.apple.quarantine` flag from the path and everything inside it. | Nothing | None; the flag is not restored |

### Permissions the menu bar app asks for

- **Accessibility** (optional): to read the text of a prompt dialog and name the app behind it. Without it, the app still sees that a prompt appeared.
- **System log** (`log stream`): to match a prompt to the program that caused it. This works only for admin accounts; on other accounts the app still runs with less detail.
- **Launch at login** (off by default): a toggle in the menu, using macOS Login Items.

### Security trade-offs

- After `hush fix chrome` or `hush fix keychain`, the programs you named can read that keychain item without asking. That is the point, and it is limited to those exact builds and that one item.
- `hush signing setup` makes your Mac trust a local certificate for code signing. Its private key lives in your login keychain.
- `hush unquarantine` turns off the Gatekeeper check for that file. Only use it on files you trust.
- Hush.app is ad-hoc signed and not notarized. The installer downloads it with `curl` (which sets no quarantine flag) and clears the quarantine attribute on the app. Read [`install.sh`](install.sh) before running it, or [build from source](#build-from-source).
- No network calls, apart from the installer downloading the release. No telemetry.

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

Every command accepts `--json` and `--yes`. `fix`, `undo`, `cargo` and `unquarantine` also accept `--dry-run`, which prints the exact change and does nothing. `hush help` lists everything.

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
hush doctor --json
```

Rules for agents:
- Run `hush doctor --json` first. If it names a launcher that reaches the real keychain, add `--use-mock-keychain` to that launcher's Chrome arguments. This changes nothing in the keychain and works on every macOS version.
- `fix chrome` and `fix keychain` change keychain access and need the user's login keychain password. Ask the user before running them, and pass the password on stdin with `--password-stdin`, never as a command-line argument. Use `--dry-run` to preview.
- On macOS 26.4 and later the keychain fixes exit non-zero without changing anything. Fall back to `--use-mock-keychain`.

The full agent guide, with every command and flag, is in [`llms.txt`](llms.txt).

The installer never prompts and is safe to re-run; re-running it upgrades. Flags and their environment variable equivalents: `--cli-only` (`HUSH_CLI_ONLY=1`), `--no-launch` (`HUSH_NO_LAUNCH=1`), `--version v0.1.2` (`HUSH_VERSION=v0.1.2`), `--from-source` (`HUSH_FROM_SOURCE=1`). Change install locations with `HUSH_PREFIX`, `HUSH_APP_DIR` and `HUSH_BIN_DIR`.

## Uninstall

First revert any keychain fixes you want gone, while the CLI still exists:

```sh
hush undo                 # list backups
hush undo <id>            # revert one
```

Then remove hush:

```sh
curl -fsSL https://raw.githubusercontent.com/siddnikh/hush/main/uninstall.sh | sh
```

This quits the app, removes the cargo runner, `~/Applications/Hush.app` and `~/.local/bin/hush`. It leaves in place, on purpose: keychain access changes you didn't undo, the "Hush Local Signing" certificate (it prints the command to delete it), binaries hush already signed, and the backups in `~/Library/Application Support/hush/`, which you can delete by hand.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/siddnikh/hush && cd hush
sh scripts/build.sh      # universal dist/hush and dist/HushBar
sh scripts/bundle.sh     # also dist/Hush.app and the release zip/tarball
```

The build uses plain `swiftc`, not Swift Package Manager. `install.sh --from-source` builds and installs in one step.

## Testing

`sim/simulate-keychain.sh stress [N]` reproduces the Chrome for Testing problem in a throwaway keychain, with no dialogs. A fake browser stores a secret, then N re-signed "updates" try to read it. It checks that the fix makes every update silent without touching the secret, that access stays limited to the fixed builds, that wrong passwords and dry runs change nothing, that undo works, and that 16 concurrent fixes don't lose each other's changes. CI runs it on pushes to `main` and on pull requests.

## Contributing

Issues and pull requests are welcome, including reports of which macOS versions the keychain fixes work or fail on. See [AGENTS.md](AGENTS.md) for the layout and conventions (it's written for AI coding agents and humans alike).

## License

MIT. See [LICENSE](LICENSE). If hush saved you some clicks, a star helps others find it.
