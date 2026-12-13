# Disable Firefox Nova (legacy Firefox builds)

This project installs Firefox AutoConfig files that unlock and set
`browser.nova.enabled` to `false`. Firefox 162 locks this preference in
`about:config`, but AutoConfig can unlock it while the old UI is still
included in Firefox. The new-tab Nova preference is also disabled when
available.

Mozilla announcements:

- [Nova preference change](https://connect.mozilla.org/t5/discussions/firefox-s-new-design-your-feedback-and-what-s-changing-in/m-p/147462)
- [Firefox AutoConfig documentation](https://support.mozilla.org/en-US/kb/customizing-firefox-using-autoconfig)
- [Firefox 162 preference defaults](https://github.com/mozilla-firefox/firefox/blob/FIREFOX_162_0_RELEASE/browser/app/profile/firefox.js)

## Standalone files

The `dist/` directory contains one self-contained installer and one
uninstaller per operating system. Each file includes the shared configuration;
no other project files, downloads, or additional runtimes are needed.

| Platform | Install | Uninstall |
| --- | --- | --- |
| Windows | `install-firefox-nova-windows.cmd` | `uninstall-firefox-nova-windows.cmd` |
| macOS | `install-firefox-nova-macos.command` | `uninstall-firefox-nova-macos.command` |
| Linux | `install-firefox-nova-linux.sh` | `uninstall-firefox-nova-linux.sh` |

Download the file for your platform and operation, close Firefox, and open it.
Restart Firefox afterward. The window shows the result for each detected
installation and waits for Enter before closing. If your installation needs
administrator access, the file reports that; it never elevates itself.

- **Windows:** double-click the `.cmd` file. For a system installation that
  requires administrator access, right-click it and select **Run as
  administrator**. Windows may show a security warning for downloaded files.
- **macOS:** double-click the `.command` file. The file must have executable
  permission; downloading or extracting it may remove that permission. If
  needed, run `chmod +x /path/to/file.command` in Terminal. Gatekeeper may
  block this unsigned file; use macOS Privacy & Security settings to approve
  it only after inspecting and trusting it. For an installation requiring
  administrator access, run `sudo /path/to/file.command` in Terminal.
- **Linux:** make the `.sh` file executable (`chmod +x /path/to/file.sh`).
  Some file managers can run it in a terminal on double-click; others open it
  as text or require a setting change. If needed, run `/path/to/file.sh` in a
  terminal instead, or `sudo /path/to/file.sh` for a system installation.

Linux and macOS do not guarantee double-click execution of downloaded scripts:
desktop settings, file permissions, and OS security policy take precedence.
Snap/Flatpak and the Firefox version restrictions described below still apply.

## Building

From a POSIX shell on Linux or macOS, run:

```sh
sh build/build.sh
sh tests/standalone.sh
```

The builder creates the six files in `dist/`; it can also take a different
output directory as its first argument. It embeds the canonical files from
`config/` and the platform installer sources. GitHub Actions verifies the
checked-in files and publishes them as a workflow artifact.

## Automatic releases

After a push to `main`, GitHub Actions builds and checks the files on Linux
and Windows. Only if both jobs succeed, it creates the next stable tag and
publishes a GitHub Release containing the six standalone files. Versions start
at `v0.1.0`; later releases increment the patch component of the highest
stable `vMAJOR.MINOR.PATCH` tag. Prerelease tags are ignored. Pull requests
are tested but do not publish releases.

Runs on the same branch are queued; GitHub limits the queue to 100 pending
runs. A failed run can be retried from Actions or by running the workflow
manually on `main`. Retrying the same commit reuses its tag and resumes an
unfinished workflow-created draft; it does not overwrite a published release
or a draft created elsewhere. The release job needs `contents: write`
permission to create tags and releases. Repository or organization policies
may require an administrator to allow that permission for GitHub Actions.

## Source files

- `config/autoconfig.js` and `config/mozilla.cfg` are shared by all platforms.
- `windows/install.ps1` supports Windows PowerShell 5.1.
- `macos/install.sh` supports macOS Shell.
- `linux/install.sh` supports Linux Shell installations with the standard
  `defaults/pref` layout.

The scripts look for all installations they can discover, report their
versions, and handle each instance separately. They do not directly edit
Firefox profiles, registry values, or OS configuration. Firefox may update a
profile preference when it applies AutoConfig, as described below.
Package-managed immutable Snap/Flatpak installations on Linux are reported as
unsupported.

## Run from source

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

Only non-ESR Firefox versions up to 162 are eligible for installation. Firefox
163+ and ESR builds are reported as unverified and left unchanged. AutoConfig
checks that `browser.nova.enabled` exists before unlocking and setting it;
if Mozilla removes the old UI, changing a preference cannot restore it.
Firefox updates may replace the installed AutoConfig files.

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
automatically. Standalone uninstallers embed the configuration used to verify
managed files, so they do not require the project directory. Keep an uninstaller
from the same build as the installer: a different build may refuse to remove
files whose embedded configuration has changed.

AutoConfig's `pref()` may also set a preference in Firefox's user profile.
Uninstall restores installation files but does not restore prior profile
preferences. If needed, use `about:config` to reset `browser.nova.enabled`
and `browser.newtabpage.activity-stream.nova.enabled` manually before
uninstalling; Firefox 162 locks them again after the AutoConfig is removed.
To update an older installation of this project, first run the uninstaller
from the same build used to install it, then use the new installer.

## Detection limits and testing

Firefox binaries report their own version using `--version`; unreadable or
unparseable versions are skipped without changing that installation. Windows
discovery checks PATH, common installation directories, read-only Mozilla/
uninstall registry entries, and running Firefox processes. macOS checks
standard application locations and Spotlight-indexed Firefox.app bundles.
Linux checks PATH, running processes, and common system/archival locations.
For a specific Linux installation, run either standalone `.sh` file with
`--firefox /path/to/firefox`. On Windows, setting `FIREFOX_NOVA_EXECUTABLE` to
the full executable path before launching selects just that installation.
Other unusual locations not found by discovery must be added to the appropriate
script's discovery list.

The current environment used to prepare this repository is Linux. Shell syntax
checks and mocked Linux/macOS install, repeat-run, restore, and version-gate
tests passed. The Windows CI job also downloads the official Firefox 162
installer from Mozilla for an isolated headless integration test; the
distributed installers themselves do not download anything. Firefox 162's
preference definitions and AutoConfig helpers were verified against Mozilla's
release source.