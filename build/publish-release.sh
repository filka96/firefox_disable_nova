#!/bin/sh
set -eu

[ "$#" -eq 2 ] || { echo "Usage: $0 COMMIT ARTIFACT_DIRECTORY" >&2; exit 2; }
commit=$(git rev-parse --verify "$1^{commit}")
artifacts=$2
marker='<!-- firefox-nova-automatic-release -->'
version_pattern='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

set -- \
  "$artifacts/install-firefox-nova-windows.cmd" \
  "$artifacts/uninstall-firefox-nova-windows.cmd" \
  "$artifacts/install-firefox-nova-macos.command" \
  "$artifacts/uninstall-firefox-nova-macos.command" \
  "$artifacts/install-firefox-nova-linux.sh" \
  "$artifacts/uninstall-firefox-nova-linux.sh"
for file in "$@"; do
  [ -f "$file" ] && [ -s "$file" ] || { printf 'Missing or empty artifact: %s\n' "$file" >&2; exit 1; }
done

git fetch --tags origin
tag=$(git tag --points-at "$commit" | grep -E "$version_pattern" | sort -V | tail -n 1 || true)
if [ -z "$tag" ]; then
  latest=$(git tag --list | grep -E "$version_pattern" | sort -V | tail -n 1 || true)
  if [ -z "$latest" ]; then
    tag=v0.1.0
  else
    prefix=${latest%.*}
    patch=${latest##*.}
    tag=$prefix.$((patch + 1))
  fi
  git tag "$tag" "$commit"
fi
git push origin "refs/tags/$tag"

if draft=$(gh release view "$tag" --json isDraft --jq .isDraft); then
  case "$draft" in
    false)
      assets=$(gh release view "$tag" --json assets --jq '.assets[].name')
      for file in "$@"; do
        printf '%s\n' "$assets" | grep -Fxq "$(basename "$file")" || {
          printf 'Published release %s is missing %s; refusing to modify it.\n' "$tag" "$(basename "$file")" >&2
          exit 1
        }
      done
      printf 'Release %s already exists with all six assets.\n' "$tag"
      exit 0
      ;;
    true)
      body=$(gh release view "$tag" --json body --jq .body)
      printf '%s\n' "$body" | grep -Fq "$marker" || {
        printf 'Draft %s was not created by this workflow; refusing to modify it.\n' "$tag" >&2
        exit 1
      }
      ;;
    *) printf 'Unexpected release state for %s: %s\n' "$tag" "$draft" >&2; exit 1 ;;
  esac
else
  gh release create "$tag" --verify-tag --draft --title "$tag" --notes "$marker
Standalone installers and uninstallers for Windows, macOS and Linux.

Firefox 161+, ESR, Snap and Flatpak are unsupported. On macOS and Linux,
downloaded files may require executable permissions and OS approval."
fi

gh release upload "$tag" "$@" --clobber
gh release edit "$tag" --draft=false
printf 'Published %s for %s.\n' "$tag" "$commit"
