#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/firefox-nova-test.XXXXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

sh "$ROOT/build/build.sh" "$WORK/dist" >/dev/null
sh "$ROOT/build/build.sh" "$WORK/dist2" >/dev/null
for file in "$WORK/dist"/*; do
  cmp "$file" "$WORK/dist2/$(basename "$file")"
done

INSTALL=$WORK/dist/install-firefox-nova-linux.sh
UNINSTALL=$WORK/dist/uninstall-firefox-nova-linux.sh
ROOT_FIREFOX="$WORK/Firefox with spaces"
mkdir -p "$ROOT_FIREFOX/defaults/pref"
cat > "$ROOT_FIREFOX/firefox" <<'FIREFOX'
#!/bin/sh
echo 'Mozilla Firefox 162.0'
FIREFOX
chmod +x "$ROOT_FIREFOX/firefox"
printf 'original configuration\n' > "$ROOT_FIREFOX/defaults/pref/autoconfig.js"

sh "$INSTALL" --firefox "$ROOT_FIREFOX/firefox"
cmp "$ROOT/config/autoconfig.js" "$ROOT_FIREFOX/defaults/pref/autoconfig.js"
cmp "$ROOT/config/mozilla.cfg" "$ROOT_FIREFOX/mozilla.cfg"
sh "$INSTALL" --firefox "$ROOT_FIREFOX/firefox"
sh "$UNINSTALL" --firefox "$ROOT_FIREFOX/firefox"
test "$(cat "$ROOT_FIREFOX/defaults/pref/autoconfig.js")" = 'original configuration'
test ! -e "$ROOT_FIREFOX/mozilla.cfg"
test ! -e "$ROOT_FIREFOX/defaults/pref/autoconfig.js.nova-backup"

sh "$ROOT/linux/install.sh" --firefox "$ROOT_FIREFOX/firefox"
sh "$UNINSTALL" --firefox "$ROOT_FIREFOX/firefox"
test "$(cat "$ROOT_FIREFOX/defaults/pref/autoconfig.js")" = 'original configuration'
test ! -e "$ROOT_FIREFOX/mozilla.cfg"

if sh "$INSTALL" --firefox '' > "$WORK/empty-path" 2>&1; then
  echo 'An empty Firefox path should not trigger automatic discovery' >&2
  exit 1
fi
grep -q 'non-empty executable path' "$WORK/empty-path"

cat > "$ROOT_FIREFOX/firefox" <<'FIREFOX'
#!/bin/sh
echo 'Mozilla Firefox 163.0'
FIREFOX
if sh "$INSTALL" --firefox "$ROOT_FIREFOX/firefox" > "$WORK/unsupported" 2>&1; then
  echo 'Unverified Firefox 163 should not be modified' >&2
  exit 1
fi
grep -q 'Firefox 163+' "$WORK/unsupported"
test ! -e "$ROOT_FIREFOX/mozilla.cfg"
if grep -q 'Restart Firefox' "$WORK/unsupported"; then
  echo 'A rejected installation should not instruct the user to restart.' >&2
  exit 1
fi

cat > "$ROOT_FIREFOX/firefox" <<'FIREFOX'
#!/bin/sh
echo 'Mozilla Firefox 162.0'
FIREFOX
printf 'unclaimed backup\n' > "$ROOT_FIREFOX/mozilla.cfg.nova-backup"
if sh "$INSTALL" --firefox "$ROOT_FIREFOX/firefox" > "$WORK/conflict" 2>&1; then
  echo 'Unclaimed backup should prevent installation' >&2
  exit 1
fi
grep -q 'unclaimed backup' "$WORK/conflict"
test "$(cat "$ROOT_FIREFOX/defaults/pref/autoconfig.js")" = 'original configuration'
test ! -e "$ROOT_FIREFOX/mozilla.cfg"

if [ "$(uname -s)" = Linux ] && [ ! -e /Applications/Firefox.app ] &&
   [ ! -e /System/Applications/Firefox.app ]; then
  APP="$WORK/Firefox.app"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/defaults/pref" "$WORK/bin" "$WORK/home"
  cat > "$APP/Contents/MacOS/firefox" <<'FIREFOX'
#!/bin/sh
echo 'Mozilla Firefox 162.0'
FIREFOX
  cat > "$WORK/bin/defaults" <<'DEFAULTS'
#!/bin/sh
echo firefox
DEFAULTS
  cat > "$WORK/bin/mdfind" <<'MDFIND'
#!/bin/sh
printf '%s\n' "$TEST_FIREFOX_APP"
MDFIND
  chmod +x "$APP/Contents/MacOS/firefox" "$WORK/bin/defaults" "$WORK/bin/mdfind"
  TEST_FIREFOX_APP=$APP
  HOME=$WORK/home
  PATH=$WORK/bin:$PATH
  export TEST_FIREFOX_APP HOME PATH
  sh "$WORK/dist/install-firefox-nova-macos.command"
  cmp "$ROOT/config/mozilla.cfg" "$APP/Contents/Resources/mozilla.cfg"
  sh "$WORK/dist/uninstall-firefox-nova-macos.command"
  test ! -e "$APP/Contents/Resources/mozilla.cfg"
fi

if base64 -d </dev/null >/dev/null 2>&1; then
  decode_flag=-d
else
  decode_flag=-D
fi
for action in install uninstall; do
  cmd=$WORK/dist/$action-firefox-nova-windows.cmd
  for file in config/autoconfig.js config/mozilla.cfg windows/install.ps1; do
    encoded=$(sed -n "s|.*Join-Path \\\$work '$file'.*FromBase64String('\\([^']*\\)').*|\\1|p" "$cmd")
    [ -n "$encoded" ]
    printf '%s' "$encoded" | base64 "$decode_flag" > "$WORK/decoded"
    cmp "$ROOT/$file" "$WORK/decoded"
  done
done

echo 'Standalone build tests passed.'
