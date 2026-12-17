#!/usr/bin/env bash
# Package addon cluster charts (used by `kbcli addon install`) and generate a
# Helm repository index. Cluster chart versions are aligned with the matching
# addon chart version so `kbcli addon install <name> --version <v>` can find
# `<name>-cluster-<v>`.
# Requires: helm, python3, pyyaml.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=hack/ci/common.sh
source "$SCRIPT_DIR/common.sh"

CHANNEL="$(kb_channel "${CHANNEL:-${GITHUB_REF_NAME:-}}")"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"
CLUSTER_DIST="$DIST_DIR/cluster-charts"
REPO_URL="https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-${CHANNEL}"

if [[ ! -d "$REPO_ROOT/addons-cluster" ]]; then
  echo "No addons-cluster directory; skipping cluster charts."
  exit 0
fi

mkdir -p "$CLUSTER_DIST"
rm -f "$CLUSTER_DIST"/*.tgz "$CLUSTER_DIST/index.yaml"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
cp -R "$REPO_ROOT/addons-cluster" "$TMP_ROOT/addons-cluster"
KBLIB_TGZ=""
if [[ -f "$TMP_ROOT/addons-cluster/kblib/Chart.yaml" ]]; then
  mkdir -p "$TMP_ROOT/kblib-pkg"
  helm package "$TMP_ROOT/addons-cluster/kblib" --destination "$TMP_ROOT/kblib-pkg" >/dev/null
  KBLIB_TGZ="$(find "$TMP_ROOT/kblib-pkg" -maxdepth 1 -name 'kblib-*.tgz' | head -1)"
fi

PACKAGED=0
for addon_dir in "$REPO_ROOT"/addons/*; do
  [[ -d "$addon_dir" ]] || continue
  addon="$(basename "$addon_dir")"
  [[ "$addon" == "kblib" ]] && continue
  [[ -f "$addon_dir/Chart.yaml" ]] || continue

  cluster_src="$TMP_ROOT/addons-cluster/$addon"
  if [[ ! -d "$cluster_src" || ! -f "$cluster_src/Chart.yaml" ]]; then
    echo "==> skip cluster chart for $addon (no addons-cluster/$addon)"
    continue
  fi

  addon_name="$(python3 - "$addon_dir/Chart.yaml" <<'PY'
import sys, yaml
c = yaml.safe_load(open(sys.argv[1])) or {}
print(c.get("name", ""))
PY
)"
  addon_version="$(python3 - "$addon_dir/Chart.yaml" <<'PY'
import sys, yaml
c = yaml.safe_load(open(sys.argv[1])) or {}
print(c.get("version", ""))
PY
)"
  cluster_name="$(python3 - "$cluster_src/Chart.yaml" <<'PY'
import sys, yaml
c = yaml.safe_load(open(sys.argv[1])) or {}
print(c.get("name", ""))
PY
)"
  cluster_version="$(python3 - "$cluster_src/Chart.yaml" <<'PY'
import sys, yaml
c = yaml.safe_load(open(sys.argv[1])) or {}
print(c.get("version", ""))
PY
)"
  if [[ -z "$addon_name" || -z "$addon_version" || -z "$cluster_name" ]]; then
    echo "ERROR: missing name/version for addon $addon or its cluster chart" >&2
    exit 1
  fi
  if [[ "$cluster_name" != "${addon_name}-cluster" ]]; then
    echo "ERROR: cluster chart name $cluster_name does not match ${addon_name}-cluster" >&2
    exit 1
  fi
  if [[ "$cluster_version" != "$addon_version" ]]; then
    echo "==> align $cluster_name version $cluster_version -> $addon_version"
    python3 - "$cluster_src/Chart.yaml" "$addon_version" <<'PY'
import sys, yaml
path, version = sys.argv[1], sys.argv[2]
with open(path) as f:
    chart = yaml.safe_load(f) or {}
chart["version"] = version
with open(path, "w") as f:
    yaml.safe_dump(chart, f, sort_keys=False)
PY
  fi

  if grep -qE '^dependencies:' "$cluster_src/Chart.yaml"; then
    if [[ -n "$KBLIB_TGZ" ]] && ! grep -E '^[[:space:]]+repository:' "$cluster_src/Chart.yaml" | grep -vqE 'file://\.\./kblib$'; then
      mkdir -p "$cluster_src/charts"
      cp "$KBLIB_TGZ" "$cluster_src/charts/"
    elif ! helm dependency build --skip-refresh "$cluster_src" >/dev/null; then
      echo "ERROR: helm dependency build failed for $cluster_name" >&2
      exit 1
    fi
  fi

  echo "==> package $cluster_name-$addon_version"
  helm package "$cluster_src" --destination "$CLUSTER_DIST" >/dev/null
  PACKAGED=$((PACKAGED + 1))
done

if [[ "$PACKAGED" -eq 0 ]]; then
  echo "No cluster charts packaged."
  exit 0
fi

helm repo index "$CLUSTER_DIST" --url "$REPO_URL"
echo "Packaged $PACKAGED cluster chart(s) into $CLUSTER_DIST (repo $REPO_URL)."
