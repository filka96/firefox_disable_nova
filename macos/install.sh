#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROJECT_DIR=$(dirname "$SCRIPT_DIR")
CONFIG_DIR=$PROJECT_DIR/config
VERBOSE=0
MODE=install

usage() { echo "Usage: $0 [--verbose] [--uninstall]"; }
for arg in "$@"; do
  case "$arg" in
    --verbose) VERBOSE=1 ;;
    --uninstall) MODE=uninstall ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
log() { [ "$VERBOSE" -eq 1 ] && printf '%s\n' "$*" >&2 || :; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

if [ "$MODE" = install ]; then
  [ -r "$CONFIG_DIR/autoconfig.js" ] && [ -r "$CONFIG_DIR/mozilla.cfg" ] || die "Expected shared config files beside this script."
fi
APPS=$(mktemp "${TMPDIR:-/tmp}/firefox-nova-apps.XXXXXX") || die "Cannot create a temporary discovery file."
MD_RESULTS=$(mktemp "${TMPDIR:-/tmp}/firefox-nova-md.XXXXXX") || die "Cannot create a temporary discovery file."
trap 'rm -f "$APPS" "$MD_RESULTS"' EXIT HUP INT TERM
add_app() {
  app=$(CDPATH= cd -- "$1" 2>/dev/null && pwd -P) || return 0
  [ -d "$app/Contents/MacOS" ] || return 0
  if ! grep -Fqx -- "$app" "$APPS" 2>/dev/null; then
    printf '%s\n' "$app" >> "$APPS"
    log "Discovered application: $app"
  fi
}

for app in /Applications/Firefox.app "$HOME/Applications/Firefox.app" /System/Applications/Firefox.app; do
  add_app "$app"
done
if command -v mdfind >/dev/null 2>&1; then
  mdfind 'kMDItemCFBundleIdentifier == "org.mozilla.firefox"' > "$MD_RESULTS" 2>/dev/null || :
  while IFS= read -r app; do
    case "$app" in *.app) add_app "$app" ;; esac
  done < "$MD_RESULTS"
fi
if [ ! -s "$APPS" ]; then
  die "Firefox.app was not found (including Spotlight-indexed applications). No files were changed."
fi

failed=0
found=0
while IFS= read -r app; do
  [ -n "$app" ] || continue
  found=$((found + 1))
  resources=$app/Contents/Resources
  executable_name=$(defaults read "$app/Contents/Info" CFBundleExecutable 2>/dev/null || :)
  executable=$app/Contents/MacOS/$executable_name
  if [ -z "$executable_name" ] || [ ! -x "$executable" ]; then
    printf 'Firefox app: %s\nStatus: executable could not be found; no changes made.\n' "$app"
    failed=1
    continue
  fi
  version_output=$("$executable" --version 2>&1) || {
    printf 'Firefox app: %s\nStatus: version could not be determined; no changes made.\n' "$app"
    failed=1
    continue
  }
  version=$(printf '%s\n' "$version_output" | sed -nE 's/.*Firefox[[:space:]]+([0-9]+(\.[0-9]+)*([a-zA-Z]+[0-9]*)?).*/\1/p' | head -n 1)
  major=$(printf '%s' "$version" | sed -nE 's/^([0-9]+).*/\1/p')
  if [ -z "$major" ]; then
    printf 'Firefox app: %s\nStatus: could not parse version (%s); no changes made.\n' "$app" "$version_output"
    failed=1
    continue
  fi
  if [ "$MODE" = install ] && printf '%s' "$version" | grep -qi 'esr'; then
    printf 'Firefox %s: %s\nStatus: ESR preference support is not verified; no changes made.\n' "$version" "$app"
    failed=1
    continue
  fi
  printf 'Firefox %s: %s\n' "$version" "$app"
  [ -d "$resources/defaults/pref" ] || {
    printf 'Status: unsupported application layout; no changes made.\n'
    failed=1
    continue
  }

  if [ "$MODE" = install ] && [ "$major" -ge 161 ]; then
    printf 'Status: Firefox 161+ does not support disabling Nova; no changes made.\n'
    failed=1
    continue
  fi
  targets="$resources/defaults/pref/autoconfig.js|$CONFIG_DIR/autoconfig.js
$resources/mozilla.cfg|$CONFIG_DIR/mozilla.cfg"
  old_ifs=$IFS
  IFS='
'
  preflight_status=0
  if [ "$MODE" = install ]; then
    for pair in $targets; do
      target=${pair%%|*}
      if [ ! -w "$(dirname "$target")" ] || { [ -e "$target" ] && [ ! -w "$target" ]; }; then
        printf 'Status: write access required for %s (use an authorized administrator account); no changes made.\n' "$(dirname "$target")"
        failed=1
        preflight_status=1
        break
      fi
    done
  fi
  install_status=$preflight_status
  changed_autoconfig=0
  changed_cfg=0
  index=0
  for pair in $targets; do
    target=${pair%%|*}; source=${pair#*|}
    backup=$target.nova-backup; marker=$target.nova-created; managed=$target.nova-managed
    index=$((index + 1))
    if [ "$MODE" = install ] && [ "$install_status" -ne 0 ]; then
      continue
    fi
    if [ "$MODE" = uninstall ]; then
      if [ -f "$backup" ] && [ -f "$managed" ]; then
        [ -f "$target" ] && cmp -s "$target" "$source" || { printf 'Status: refusing to overwrite modified/missing %s.\n' "$target" >&2; failed=1; continue; }
        cp -p "$backup" "$target" && rm -f "$backup" "$managed" || failed=1
      elif [ -e "$managed" ]; then
        printf 'Status: managed-file marker has no backup: %s.\n' "$managed" >&2
        failed=1
      elif [ -e "$backup" ]; then
        printf 'Status: refusing to restore unclaimed backup %s.\n' "$backup" >&2
        failed=1
      elif [ -f "$marker" ]; then
        [ -f "$target" ] && cmp -s "$target" "$source" || { printf 'Status: refusing to remove modified/missing %s.\n' "$target" >&2; failed=1; continue; }
        rm -f "$target" "$marker" || failed=1
      else
        log "No managed file to remove: $target"
      fi
      continue
    fi
    if [ -e "$managed" ]; then
      [ -f "$backup" ] && [ -f "$target" ] && cmp -s "$target" "$source" || { printf 'Status: managed file or backup is missing/modified; refusing to overwrite %s.\n' "$target" >&2; failed=1; install_status=1; break; }
      continue
    fi
    if [ -e "$backup" ]; then
      printf 'Status: unclaimed backup exists; refusing to overwrite %s.\n' "$target" >&2
      failed=1
      install_status=1
      break
    fi
    if [ -e "$marker" ]; then
      [ -f "$target" ] && cmp -s "$target" "$source" || { printf 'Status: managed file %s was changed; refusing to overwrite it.\n' "$target" >&2; failed=1; install_status=1; break; }
      continue
    fi
    if [ -e "$target" ]; then cp -p "$target" "$backup" || { failed=1; install_status=1; break; }; else : > "$marker" || { failed=1; install_status=1; break; }; fi
    temp=$target.nova-tmp.$$
    if ! cp "$source" "$temp" || ! chmod 644 "$temp" || ! mv -f "$temp" "$target" ||
       { [ -f "$backup" ] && ! : > "$managed"; }; then
      rm -f "$temp"
      if [ -f "$backup" ]; then cp -p "$backup" "$target" && rm -f "$backup" "$managed"; else rm -f "$target" "$marker"; fi
      printf 'Status: could not install %s; restored its prior state.\n' "$target" >&2
      failed=1
      install_status=1
      break
    fi
    if [ "$index" -eq 1 ]; then changed_autoconfig=1; else changed_cfg=1; fi
  done
  if [ "$MODE" = install ] && [ "$install_status" -ne 0 ]; then
    if [ "$changed_autoconfig" -eq 1 ]; then
      target=$resources/defaults/pref/autoconfig.js
      if [ -f "$target.nova-backup" ]; then cp -p "$target.nova-backup" "$target" && rm -f "$target.nova-backup" "$target.nova-managed"; else rm -f "$target" "$target.nova-created" "$target.nova-managed"; fi
    fi
    if [ "$changed_cfg" -eq 1 ]; then
      target=$resources/mozilla.cfg
      if [ -f "$target.nova-backup" ]; then cp -p "$target.nova-backup" "$target" && rm -f "$target.nova-backup" "$target.nova-managed"; else rm -f "$target" "$target.nova-created" "$target.nova-managed"; fi
    fi
  fi
  IFS=$old_ifs
  if [ "$MODE" = install ] && [ "$install_status" -eq 0 ]; then
    printf 'Status: installed. Restart Firefox to apply the change.\n'
  elif [ "$MODE" = uninstall ] && [ "$failed" -eq 0 ]; then
    printf 'Status: restored/removed AutoConfig files.\n'
  fi
done < "$APPS"

[ "$found" -gt 0 ] || die "No Firefox installations found."
[ "$MODE" = uninstall ] || printf '\nRestart Firefox for changes to take effect.\n'
exit "$failed"
