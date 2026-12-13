#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROJECT_DIR=$(dirname "$SCRIPT_DIR")
CONFIG_DIR=$PROJECT_DIR/config
VERBOSE=0
MODE=install
FIREFOX_EXECUTABLE=

usage() {
  echo "Usage: $0 [--verbose] [--uninstall] [--firefox PATH]"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --verbose) VERBOSE=1 ;;
    --uninstall) MODE=uninstall ;;
    --firefox)
      [ "$#" -ge 2 ] || { usage >&2; exit 2; }
      [ -n "$2" ] || { echo "Error: --firefox requires a non-empty executable path." >&2; exit 2; }
      FIREFOX_EXECUTABLE=$2
      shift
      ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done

log() { [ "$VERBOSE" -eq 1 ] && printf '%s\n' "$*" >&2 || :; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[ -r "$CONFIG_DIR/autoconfig.js" ] && [ -r "$CONFIG_DIR/mozilla.cfg" ] || {
  [ "$MODE" = uninstall ] || die "Expected config/autoconfig.js and config/mozilla.cfg beside this script."
}

TMP_CANDIDATES=$(mktemp "${TMPDIR:-/tmp}/firefox-nova.XXXXXX") || die "Cannot create a temporary discovery file."
TMP_ROOTS=$(mktemp "${TMPDIR:-/tmp}/firefox-nova-roots.XXXXXX") || die "Cannot create a temporary discovery file."
trap 'rm -f "$TMP_CANDIDATES" "$TMP_ROOTS"' EXIT HUP INT TERM

add_candidate() {
  candidate=$1
  [ -x "$candidate" ] || return 0
  if ! grep -Fqx -- "$candidate" "$TMP_CANDIDATES" 2>/dev/null; then
    printf '%s\n' "$candidate" >> "$TMP_CANDIDATES"
    log "Discovered executable: $candidate"
  fi
}

if [ -n "$FIREFOX_EXECUTABLE" ]; then
  add_candidate "$FIREFOX_EXECUTABLE"
else
  for name in firefox firefox-esr; do
    command -v "$name" >/dev/null 2>&1 && add_candidate "$(command -v "$name")"
  done

  for candidate in \
    /usr/lib/firefox/firefox /usr/lib64/firefox/firefox /usr/lib/firefox-esr/firefox-esr \
    /opt/firefox/firefox /usr/local/firefox/firefox \
    /snap/firefox/current/usr/lib/firefox/firefox \
    /var/lib/flatpak/app/org.mozilla.firefox/current/active/files/lib/firefox/firefox \
    "${HOME:-}/.local/share/flatpak/app/org.mozilla.firefox/current/active/files/lib/firefox/firefox"
  do
    add_candidate "$candidate"
  done

  if [ -d /proc ]; then
    for proc_exe in /proc/[0-9]*/exe; do
      [ -e "$proc_exe" ] || continue
      running=$(readlink "$proc_exe" 2>/dev/null || :)
      case "${running##*/}" in firefox|firefox-bin|firefox-esr) add_candidate "$running" ;; esac
    done
  fi
fi

if [ ! -s "$TMP_CANDIDATES" ]; then
  die "Firefox was not found. No files were changed."
fi

failed=0
found=0
installed=0
while IFS= read -r executable; do
  [ -n "$executable" ] || continue
  found=$((found + 1))
  raw_executable=$executable
  resolved=$(readlink -f "$executable" 2>/dev/null || printf '%s' "$executable")

  case "$raw_executable:$resolved" in
    *"/snap/"*|*"/flatpak/"*|*/usr/bin/flatpak*|*/usr/bin/snap*)
      printf 'Firefox instance: %s\nStatus: unsupported immutable Snap/Flatpak install; no changes made.\n' "$raw_executable"
      failed=1
      continue
      ;;
  esac
  install_root=$(dirname "$resolved")
  if grep -Fqx -- "$install_root" "$TMP_ROOTS" 2>/dev/null; then
    log "Skipping duplicate executable for installation: $raw_executable"
    continue
  fi
  printf '%s\n' "$install_root" >> "$TMP_ROOTS"

  version_output=$("$raw_executable" --version 2>&1) || {
    printf 'Firefox instance: %s\nStatus: could not determine version; no changes made.\n' "$raw_executable"
    failed=1
    continue
  }
  version=$(printf '%s\n' "$version_output" | sed -nE 's/.*Firefox[[:space:]]+([0-9]+(\.[0-9]+)*([a-zA-Z]+[0-9]*)?).*/\1/p' | head -n 1)
  major=$(printf '%s' "$version" | sed -nE 's/^([0-9]+).*/\1/p')
  if [ -z "$major" ]; then
    printf 'Firefox instance: %s\nStatus: could not parse version (%s); no changes made.\n' "$raw_executable" "$version_output"
    failed=1
    continue
  fi
  if [ "$MODE" = install ] && printf '%s' "$version" | grep -qi 'esr'; then
    printf 'Firefox %s at %s\nStatus: ESR preference support is not verified; no changes made.\n' "$version" "$raw_executable"
    failed=1
    continue
  fi

  [ -d "$install_root/defaults/pref" ] || {
    printf 'Firefox %s at %s\nStatus: unsupported layout (defaults/pref not found); no changes made.\n' "$version" "$install_root"
    failed=1
    continue
  }
  autoconfig_target=$install_root/defaults/pref/autoconfig.js
  cfg_target=$install_root/mozilla.cfg

  printf 'Firefox %s: %s\n' "$version" "$install_root"
  if [ "$MODE" = install ] && [ "$major" -ge 163 ]; then
    printf 'Status: Firefox 163+ has not been verified; no changes made.\n'
    failed=1
    continue
  fi
  if [ ! -w "$install_root" ] || [ ! -w "$install_root/defaults/pref" ]; then
    printf 'Status: write access required for %s and %s; rerun the standalone file with sudo if this is a system installation. No changes made.\n' "$install_root" "$install_root/defaults/pref"
    failed=1
    continue
  fi
  if [ "$MODE" = uninstall ]; then
    for pair in "$autoconfig_target|$CONFIG_DIR/autoconfig.js" "$cfg_target|$CONFIG_DIR/mozilla.cfg"; do
      target=${pair%%|*}; source=${pair#*|}
      backup=$target.nova-backup; marker=$target.nova-created; managed=$target.nova-managed
      if [ -f "$backup" ] && [ -f "$managed" ]; then
        [ -f "$target" ] && cmp -s "$target" "$source" || {
          printf 'Status: refusing to overwrite modified or missing file %s.\n' "$target" >&2
          failed=1
          continue
        }
        cp -p "$backup" "$target" && rm -f "$backup" "$managed" || failed=1
      elif [ -e "$managed" ]; then
        printf 'Status: managed-file marker has no backup: %s.\n' "$managed" >&2
        failed=1
      elif [ -e "$backup" ]; then
        printf 'Status: refusing to restore unclaimed backup %s.\n' "$backup" >&2
        failed=1
      elif [ -f "$marker" ]; then
        [ -f "$target" ] && cmp -s "$target" "$source" || {
          printf 'Status: refusing to remove modified or missing file %s.\n' "$target" >&2
          failed=1
          continue
        }
        rm -f "$target" "$marker" || failed=1
      else
        log "No managed file to remove: $target"
      fi
    done
    [ "$failed" -eq 0 ] && printf 'Status: restored/removed AutoConfig files.\n'
    continue
  fi

  install_one() {
    target=$1 source=$2
    backup=$target.nova-backup marker=$target.nova-created managed=$target.nova-managed
    did_change=0
    if [ -e "$managed" ]; then
      [ -f "$backup" ] && [ -f "$target" ] && cmp -s "$target" "$source" || {
        printf 'Status: managed file or backup is missing/modified; refusing to overwrite %s.\n' "$target" >&2
        return 1
      }
      return 0
    fi
    if [ -e "$backup" ]; then
      printf 'Status: unclaimed backup exists; refusing to overwrite %s.\n' "$target" >&2
      return 1
    fi
    if [ -e "$marker" ]; then
      [ -f "$target" ] && cmp -s "$target" "$source" || {
        printf 'Status: managed file %s was changed; refusing to overwrite it.\n' "$target" >&2
        return 1
      }
      return 0
    fi
    if [ -e "$target" ]; then
      cp -p "$target" "$backup" || return 1
    else
      : > "$marker" || return 1
    fi
    temp=$target.nova-tmp.$$
    if ! cp "$source" "$temp" || ! chmod 644 "$temp" || ! mv -f "$temp" "$target" ||
       { [ -f "$backup" ] && ! : > "$managed"; }; then
      rm -f "$temp"
      if [ -f "$backup" ]; then cp -p "$backup" "$target" && rm -f "$backup" "$managed"; else rm -f "$target" "$marker"; fi
      return 1
    fi
    did_change=1
  }

  changed_autoconfig=0
  changed_cfg=0
  install_status=0
  if install_one "$autoconfig_target" "$CONFIG_DIR/autoconfig.js"; then
    changed_autoconfig=$did_change
  else
    install_status=1
  fi
  if [ "$install_status" -eq 0 ]; then
    if install_one "$cfg_target" "$CONFIG_DIR/mozilla.cfg"; then
      changed_cfg=$did_change
    else
      install_status=1
    fi
  fi
  if [ "$install_status" -ne 0 ]; then
    if [ "$changed_autoconfig" -eq 1 ]; then
      if [ -f "$autoconfig_target.nova-backup" ]; then cp -p "$autoconfig_target.nova-backup" "$autoconfig_target" && rm -f "$autoconfig_target.nova-backup" "$autoconfig_target.nova-managed"; else rm -f "$autoconfig_target" "$autoconfig_target.nova-created" "$autoconfig_target.nova-managed"; fi
    fi
    if [ "$changed_cfg" -eq 1 ]; then
      if [ -f "$cfg_target.nova-backup" ]; then cp -p "$cfg_target.nova-backup" "$cfg_target" && rm -f "$cfg_target.nova-backup" "$cfg_target.nova-managed"; else rm -f "$cfg_target" "$cfg_target.nova-created" "$cfg_target.nova-managed"; fi
    fi
    printf 'Status: installation failed; prior state restored where possible.\n' >&2
    failed=1
  else
    installed=1
    printf 'Status: installed. Restart Firefox to apply the change.\n'
  fi
done < "$TMP_CANDIDATES"

[ "$found" -gt 0 ] || die "No usable Firefox executable was found."
[ "$MODE" = uninstall ] || [ "$installed" -eq 0 ] || printf '\nRestart Firefox for changes to take effect.\n'
exit "$failed"
