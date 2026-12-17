#!/usr/bin/env bash
# Package changed addon charts (or all with ALL_CHARTS=1) into DIST_DIR.
# Writes <name>-<version>.tgz plus manifest-<channel>.txt.
# Requires: helm, python3.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=hack/ci/common.sh
source "$SCRIPT_DIR/common.sh"

CHANNEL="$(kb_channel "${CHANNEL:-${GITHUB_REF_NAME:-}}")"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"
mkdir -p "$DIST_DIR"

ADDONS_LIST="$(kb_select_charts || true)"
if [[ -z "$ADDONS_LIST" ]]; then
  echo "No addon charts changed; nothing to package."
  exit 0
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

MANIFEST="$DIST_DIR/manifest-${CHANNEL}.txt"
: > "$MANIFEST"
PACKAGED=0
while IFS= read -r addon; do
  [[ -n "$addon" ]] || continue
  src="$REPO_ROOT/addons/$addon"
  if [[ ! -d "$src" ]] || ! kb_is_addon_chart "$src"; then
    continue
  fi

  work="$TMP_ROOT/$addon"
  mkdir -p "$work"
  kb_prepare_chart_copy "$addon" "$work"
  chart="$work/addons/$addon"

  if grep -qE '^dependencies:' "$chart/Chart.yaml"; then
    if ! helm dependency build "$chart" >/dev/null; then
      echo "ERROR: helm dependency build failed for $addon" >&2
      exit 1
    fi
  fi

  name="$(python3 - "$chart/Chart.yaml" <<'PY'
import sys, yaml
c = yaml.safe_load(open(sys.argv[1])) or {}
print(c.get("name", ""))
PY
)"
  version="$(python3 - "$chart/Chart.yaml" <<'PY'
import sys, yaml
c = yaml.safe_load(open(sys.argv[1])) or {}
print(c.get("version", ""))
PY
)"
  if [[ -z "$name" || -z "$version" ]]; then
    echo "ERROR: missing name/version in $addon/Chart.yaml" >&2
    exit 1
  fi

  echo "==> package $name-$version"
  helm package "$chart" --destination "$DIST_DIR" >/dev/null
  pkg="$DIST_DIR/${name}-${version}.tgz"
  if [[ ! -f "$pkg" ]]; then
    echo "ERROR: expected package $pkg not found" >&2
    exit 1
  fi
  printf '%s %s %s\n' "$name" "$version" "$(kb_sha256 "$pkg")" >> "$MANIFEST"
  PACKAGED=$((PACKAGED + 1))
done <<< "$ADDONS_LIST"

if [[ "$PACKAGED" -eq 0 ]]; then
  echo "No addon charts packaged."
  rm -f "$MANIFEST"
  exit 0
fi
sort -o "$MANIFEST" "$MANIFEST"
echo "Packaged $PACKAGED chart(s) into $DIST_DIR (channel $CHANNEL)."
