#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/firefox-nova-release-test.XXXXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/mock" "$WORK/empty"
git init -q --bare "$WORK/remote.git"
git init -q "$WORK/repo"
git -C "$WORK/repo" remote add origin "$WORK/remote.git"
git -C "$WORK/repo" -c user.name=Test -c user.email=test@example.invalid \
  commit -q --allow-empty -m first
sh "$ROOT/build/build.sh" "$WORK/assets" >/dev/null

cat > "$WORK/bin/gh" <<'MOCK'
#!/bin/sh
set -eu
[ "$1" = release ] || exit 1
operation=$2
tag=$3
shift 3
case "$operation" in
  view)
    [ -f "$MOCK_DIR/$tag.state" ] || exit 1
    case "$2" in
      isDraft) cat "$MOCK_DIR/$tag.state" ;;
      body) cat "$MOCK_DIR/$tag.body" ;;
      assets) cat "$MOCK_DIR/$tag.assets" ;;
      *) exit 1 ;;
    esac
    ;;
  create)
    echo true > "$MOCK_DIR/$tag.state"
    while [ "$#" -gt 0 ]; do
      if [ "$1" = --notes ]; then
        printf '%s\n' "$2" > "$MOCK_DIR/$tag.body"
        break
      fi
      shift
    done
    ;;
  upload)
    echo "$tag" >> "$MOCK_DIR/uploads"
    if [ "${MOCK_FAIL_ONCE:-0}" = 1 ] && [ ! -e "$MOCK_DIR/failed" ]; then
      : > "$MOCK_DIR/failed"
      exit 1
    fi
    : > "$MOCK_DIR/$tag.assets"
    for file in "$@"; do
      case "$file" in
        --*) ;;
        *) basename "$file" >> "$MOCK_DIR/$tag.assets" ;;
      esac
    done
    ;;
  edit) echo false > "$MOCK_DIR/$tag.state" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$WORK/bin/gh"
PATH=$WORK/bin:$PATH
MOCK_DIR=$WORK/mock
MOCK_FAIL_ONCE=1
export PATH MOCK_DIR MOCK_FAIL_ONCE
cd "$WORK/repo"

if sh "$ROOT/build/publish-release.sh" HEAD "$WORK/empty" >/dev/null 2>&1; then
  echo 'Missing artifacts should stop publication.' >&2
  exit 1
fi
[ -z "$(git tag --list)" ]

if sh "$ROOT/build/publish-release.sh" HEAD "$WORK/assets"; then
  echo 'Simulated upload failure should fail the release.' >&2
  exit 1
fi
[ "$(git rev-parse v0.1.0)" = "$(git rev-parse HEAD)" ]
[ "$(cat "$MOCK_DIR/v0.1.0.state")" = true ]
sh "$ROOT/build/publish-release.sh" HEAD "$WORK/assets"
[ "$(cat "$MOCK_DIR/v0.1.0.state")" = false ]
[ "$(wc -l < "$MOCK_DIR/v0.1.0.assets" | tr -d ' ')" = 6 ]
uploads=$(wc -l < "$MOCK_DIR/uploads")
sh "$ROOT/build/publish-release.sh" HEAD "$WORK/assets"
[ "$(wc -l < "$MOCK_DIR/uploads")" = "$uploads" ]

cp "$MOCK_DIR/v0.1.0.assets" "$WORK/all-assets"
sed '1d' "$WORK/all-assets" > "$MOCK_DIR/v0.1.0.assets"
if sh "$ROOT/build/publish-release.sh" HEAD "$WORK/assets" > "$WORK/missing-asset" 2>&1; then
  echo 'An incomplete published release should not be modified.' >&2
  exit 1
fi
grep -q 'refusing to modify' "$WORK/missing-asset"
[ "$(wc -l < "$MOCK_DIR/uploads")" = "$uploads" ]
cp "$WORK/all-assets" "$MOCK_DIR/v0.1.0.assets"

git tag v9.0.0-rc.1 HEAD
git -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m second
sh "$ROOT/build/publish-release.sh" HEAD "$WORK/assets"
[ "$(git rev-parse v0.1.1)" = "$(git rev-parse HEAD)" ]
[ "$(cat "$MOCK_DIR/v0.1.1.state")" = false ]

git -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m third
git tag v0.1.2 HEAD
echo true > "$MOCK_DIR/v0.1.2.state"
echo 'Other draft' > "$MOCK_DIR/v0.1.2.body"
if sh "$ROOT/build/publish-release.sh" HEAD "$WORK/assets" > "$WORK/unmanaged" 2>&1; then
  echo 'An unmanaged draft should not be modified.' >&2
  exit 1
fi
grep -q 'refusing to modify' "$WORK/unmanaged"
[ "$(cat "$MOCK_DIR/v0.1.2.state")" = true ]

echo 'Release automation tests passed.'
