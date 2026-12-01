# Working on hush

Instructions for AI coding agents (and humans) changing this repository.

## Layout

- `Sources/HushCore/` shared logic (keychain, signing, TCC, quarantine). `Version.swift` holds the version string; `scripts/bundle.sh` and the release workflow read it from there.
- `Sources/hush/` the CLI.
- `Sources/HushBar/` the menu bar app (`LSUIElement`, bundle id `dev.hush.HushBar`).
- `scripts/build.sh` builds universal `dist/hush` and `dist/HushBar`. `scripts/bundle.sh` builds, then assembles and ad-hoc signs `dist/Hush.app` and the release archives.
- `install.sh` / `uninstall.sh` are POSIX `sh`, piped from curl. They must never prompt and must stay idempotent.

## Building

- Build with `sh scripts/build.sh` (or `sh scripts/bundle.sh`). Do not use `swift build` or add a `Package.swift`: SwiftPM fails to load manifests on some Command Line Tools installs, so the build is plain `swiftc`.
- HushCore is compiled into the same module as each executable. Do not write `import HushCore`; it will fail.
- `ARCHS=arm64 sh scripts/build.sh` builds a single slice for faster iteration. Releases must stay universal.
- Minimum deployment target is macOS 13.0. Gate newer APIs with `if #available`.

## CLI contract

- Every command accepts `--json` (one JSON object on stdout, nothing else on stdout) and `--yes` (no confirmation prompts). Exit non-zero on failure, including in `--json` mode.
- Secrets come from stdin (`--password-stdin`), never from argv or environment variables.
- `install.sh` runs `hush version` and `hush doctor`; `uninstall.sh` runs `hush cargo uninstall-runner --yes`, which must succeed when no runner is installed.

## Testing

- Never test against the real login keychain or the user's real TCC database. Use a throwaway keychain via `HUSH_KEYCHAIN`. Only keychains created under `~/Library/Keychains` get the partition-list format the login keychain uses, so create it there with a `hush-test-` prefix, then delete it.
- Never trigger a visible macOS dialog during tests: unlock throwaway keychains right after creating them (`security unlock-keychain -p` and `security set-keychain-settings` with no timeout) so they never auto-lock.
- Test the installer with `HUSH_PREFIX`, `HUSH_APP_DIR`, `HUSH_BIN_DIR` pointing at a temp dir, and `HUSH_ZIP=dist/hush-macos-universal.zip` to skip the network.
- Run `shellcheck -s sh install.sh uninstall.sh scripts/bundle.sh scripts/build.sh` after editing shell scripts.

## Style

- No comments unless the why is non-obvious: a hidden constraint, a workaround for a specific macOS bug, behavior that would surprise a reader. Do not describe what the code does or reference the task that added it.
- Keep user-facing docs honest: hush prevents prompts; it cannot dismiss a dialog that is already on screen.
