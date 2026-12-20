# Installer integration tests

These tests exercise the standalone installers:

- `scripts/install-hugo.sh`
- `scripts/install-dart-sass.sh`
- `scripts/install-rclone.sh`
- `scripts/install-hugo.ps1`
- `scripts/install-dart-sass.ps1`
- `scripts/install-rclone.ps1`

Run the full Linux suite from the repository root:

```sh
sh scripts/tests/run-installer-tests.sh
```

The suite installs real release assets into a temporary directory, which means roughly 100 MB of downloads. It runs `sh -n`, `dash -n`, and `shellcheck` when they are available. The cases cover defaults, opt-outs, machine-readable output, idempotency, old releases, failure isolation, Debian `.deb` extraction, escalation ordering (`sudo`, then `run0` on systemd with polkit, then `doas`/`pfexec`), explicit `--escalation-tool` selection and validation, Dart Sass libc and asset naming, and the GitHub proxy dry-run contract and validation. The Rclone suite additionally covers `SHA256SUMS` verification including the PGP-armored format and mismatch failure, the bundled manpage with no default `mandb` run (scoped `--mandb` only), completion generation via file arguments, beta-channel conflicts, and the GitHub → proxy → downloads.rclone.org download topology; most of its install cases run against a local fixture release served from 127.0.0.1 instead of downloading the real archives.

Run the focused no-gzip regression check separately:

```sh
sh scripts/tests/no-gzip.test.sh
```

It checks that Hugo extras skip manpages when `gzip` is missing, while completions and the Hugo binary still succeed. `KEEP=1` keeps failed suite artifacts for debugging.

## PowerShell installers (Windows)

The PowerShell suites run on Windows PowerShell 5.1 and PowerShell 7.x. They need no GitHub access, administrator rights, Pester, Python, or Node.js. The Hugo suite compiles a small fake `hugo.exe` with the in-box .NET Framework compiler, both suites build release fixtures, and a loopback HTTP fixture server serves them.

Run all suites from the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tests/run-installer-tests.ps1
pwsh -NoProfile -File scripts/tests/run-installer-tests.ps1
```

Run one suite directly:

```powershell
pwsh -NoProfile -File scripts/tests/install-hugo.tests.ps1
pwsh -NoProfile -File scripts/tests/install-dart-sass.tests.ps1
pwsh -NoProfile -File scripts/tests/install-rclone.tests.ps1
```

Useful options:

- `-Filter 'checksum'` runs only cases whose name matches the regular expression.
- `-Keep` keeps the temporary workspace for debugging.

The suites cover help and validation errors, dry-run asset naming for old Hugo releases, the Extended/Deploy edition chain, latest resolution, same-version edition replacement, the no-manpage-on-Windows rule (no `-Man` switch, legacy `hugo*.1.gz` cleaned up only at uninstall), the Windows 7 version pin and `-AllowUnsupported` override, checksum and GitHub/embedded digest verification, checksum and digest mismatches, staged-before-write and installed-binary smoke tests, the PE subsystem pre-check, zip-slip rejection, transient HTTP retries, install/skip/force/update flows, extras under `<InstallDir>\share`, persistent PATH updates (the real `User` scope, snapshotted and restored), uninstall (including empty-directory cleanup), `GITHUB_OUTPUT`/`GITHUB_PATH`, and the `HUGO_*`/`DART_SASS_*`/`RCLONE_*` environment variables. The Rclone suite additionally covers PGP-armored `SHA256SUMS` verification and digest fallback, the rolling beta channel, completions generated straight to files (including the pre-v1.64.0 releases without PowerShell completion), `RCLONE_VERSION` scrubbing for every `rclone.exe` child, the downloads.rclone.org mirror fallback, and the no-manpage-on-Windows rule (`-Man` is rejected as an unknown parameter).

The GitHub proxy cases cover an explicit proxy, automatic download fallback, API-proxy fallback after a failed official API, the rule that `auto` never uses an API proxy when a token is set, and rejection of download-only services for `-GitHubApiProxy`. The fixture server emulates the `{base}/https://github.com/...` prefix and rejects any proxied request that carries an `Authorization` header, so a token leak fails the test.

The in-memory cases load the installer with `[scriptblock]::Create`, so `$PSCommandPath` is empty, just as it is with `irm ... | iex`. They run the privileged helper through the hidden `-TestElevation` switch (no UAC prompt), assert that the `-File ''` failure is gone, and print a sentinel afterward to prove the installer did not close the host. Real UAC still needs an interactive desktop and a person to approve the prompt. The helpers default `HUGO_NO_PATH`/`DART_SASS_NO_PATH`/`RCLONE_NO_PATH` to `1` and clear the inherited `GITHUB_PATH`/`GITHUB_OUTPUT`, so a test run leaves the real PATH and the runner's workflow files unchanged.

The helpers live in `scripts/tests/installer-test-helpers.ps1`, and the fixture server lives in `scripts/tests/fixture-server.ps1`.

CI runs all suites in `.github/workflows/action-tests.yml` (`installer-powershell`). The POSIX suite runs in `installer-integration` and `hugo-no-gzip`. Other action-test jobs cover Termux package-manager fallback, Windows Git Bash/MSYS, and macOS `.pkg` paths.
