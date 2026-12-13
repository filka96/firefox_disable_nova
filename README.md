# Disable Firefox Nova (legacy Firefox builds)

This project installs Firefox AutoConfig files that set
`browser.nova.enabled` to `false`. It does **not** disable Nova on current
Firefox releases: Mozilla removed/locked this switch in Firefox 161 and later.
The scripts stop before changing files when they detect version 161 or newer.

Mozilla announcements:

- [Nova preference change](https://connect.mozilla.org/t5/discussions/firefox-s-new-design-your-feedback-and-what-s-changing-in/m-p/147462)
- [Firefox AutoConfig documentation](https://support.mozilla.org/en-US/kb/customizing-firefox-using-autoconfig)

## Files

- `config/autoconfig.js` and `config/mozilla.cfg` are shared by all platforms.
- `windows/install.ps1` supports Windows PowerShell 5.1.
- `macos/install.sh` supports macOS Shell.
- `linux/install.sh` supports Linux Shell installations with the standard
  `defaults/pref` layout.

The scripts look for all installations they can discover, report their
versions, and handle each instance separately. They do not modify Firefox
profiles, registry values, or OS configuration. Package-managed immutable
Snap/Flatpak installations on Linux are reported as unsupported.

## Run

Keep the directory structure intact. Close Firefox first. From the project
directory:

**Windows (PowerShell):**

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\windows\install.ps1
```

Use an elevated PowerShell only if the detected installation is system-wide
and your account lacks write access. `-VerboseOutput` adds diagnostic output.

**macOS:**

```sh
sh macos/install.sh
```

**Linux:**

```sh
sh linux/install.sh
```

Use `--verbose` for additional diagnostics. Use elevated privileges only when
needed for a system installation. The scripts do not invoke package managers
or contact external servers.

Only non-ESR Firefox versions below 161 are eligible for installation. ESR
builds are reported as unsupported and left unchanged because the Nova
preference's availability is not verified across ESR branches. The AutoConfig
file also checks that the build exposes the boolean `browser.nova.enabled`
preference before setting it, and reports an error rather than setting an
unknown preference.

## Restore / uninstall

Close Firefox and run the same platform script with `--uninstall`:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\windows\install.ps1 -Uninstall
```

```sh
sh macos/install.sh --uninstall
sh linux/install.sh --uninstall
```

Before installation, existing files are saved alongside the AutoConfig file
with the suffix `.nova-backup` and tracked with `.nova-managed`. If the
installer created a file, it records a `.nova-created` marker instead.
Uninstall restores backups or removes files created by this project. If a
managed file was edited after installation, the script refuses to replace or
remove it. Existing unclaimed backups are never overwritten or restored
automatically. Keep this project directory available until uninstall
completes; the shared config files are used to verify that managed files have
not been changed.

## Detection limits and testing

Firefox binaries report their own version using `--version`; unreadable or
unparseable versions are skipped without changing that installation. Windows
discovery checks PATH, common installation directories, read-only Mozilla/
uninstall registry entries, and running Firefox processes. macOS checks
standard application locations and Spotlight-indexed Firefox.app bundles.
Linux checks PATH, running processes, and common system/archival locations.
Unusual custom locations not found by these mechanisms must be added to the
appropriate script's discovery list.

The current environment used to prepare this repository is Linux. Shell syntax
checks and mocked Linux/macOS install, repeat-run, restore, and version-gate
tests passed. Windows execution and end-to-end testing against Firefox builds
with the preference present have not been performed.