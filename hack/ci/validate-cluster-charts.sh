#!/usr/bin/env bash
# Lint, render and statically check changed cluster charts (or all with
# ALL_CHARTS=1) used by `kbcli addon install`.
# Requires: helm, python3 (for YAML parsing).

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=hack/ci/common.sh
source "$SCRIPT_DIR/common.sh"

if [[ ! -d "$REPO_ROOT/addons-cluster" ]]; then
  echo "No addons-cluster directory; nothing to validate."
  exit 0
fi

if [[ "${ALL_CHARTS:-}" == "1" ]]; then
  CHARTS="$(find "$REPO_ROOT/addons-cluster" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort)"
elif [[ -n "${CLUSTER_CHART_DIRS:-}" ]]; then
  CHARTS="$(printf '%s\n' $CLUSTER_CHART_DIRS | sort -u)"
else
  base="${BASE_REF:-}"
  changed=""
  if [[ -n "$base" && ! "$base" =~ ^0+$ ]] && git -C "$REPO_ROOT" rev-parse --verify "$base^{commit}" >/dev/null 2>&1; then
    changed="$(git -C "$REPO_ROOT" diff --name-only "$base" HEAD -- 'addons-cluster/' 2>/dev/null || true)"
  elif git -C "$REPO_ROOT" rev-parse --verify 'HEAD^' >/dev/null 2>&1; then
    changed="$(git -C "$REPO_ROOT" diff-tree --no-commit-id --name-only -r HEAD -- 'addons-cluster/' 2>/dev/null || true)"
  fi
  CHARTS="$(printf '%s\n' "$changed" | awk -F/ '$1 == "addons-cluster" && NF >= 2 { print $2 }' | sort -u)"
fi

if [[ -z "$CHARTS" ]]; then
  echo "No cluster charts changed; nothing to validate."
  exit 0
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
cp -R "$REPO_ROOT/addons-cluster" "$TMP_ROOT/addons-cluster"
KBLIB_TGZ=""
if [[ -f "$TMP_ROOT/addons-cluster/kblib/Chart.yaml" ]]; then
  mkdir -p "$TMP_ROOT/kblib-pkg"
  helm package "$TMP_ROOT/addons-cluster/kblib" --destination "$TMP_ROOT/kblib-pkg" >/dev/null
  KBLIB_TGZ="$(find "$TMP_ROOT/kblib-pkg" -maxdepth 1 -name 'kblib-*.tgz' | head -1)"
fi

FAILED=0
COUNT=0
while IFS= read -r chart_name; do
  [[ -n "$chart_name" ]] || continue
  chart="$TMP_ROOT/addons-cluster/$chart_name"
  if [[ ! -d "$chart" || ! -f "$chart/Chart.yaml" ]]; then
    echo "skip $chart_name (Chart.yaml missing)"
    continue
  fi
  if ! kb_is_addon_chart "$chart"; then
    echo "skip $chart_name (library chart)"
    continue
  fi

  echo "==> validate cluster chart: $chart_name"
  COUNT=$((COUNT + 1))
  if grep -qE '^dependencies:' "$chart/Chart.yaml"; then
    if [[ -n "$KBLIB_TGZ" ]] && ! grep -E '^[[:space:]]+repository:' "$chart/Chart.yaml" | grep -vqE 'file://\.\./kblib$'; then
      mkdir -p "$chart/charts"
      cp "$KBLIB_TGZ" "$chart/charts/"
    elif ! helm dependency build --skip-refresh "$chart" >/dev/null; then
      echo "ERROR: helm dependency build failed for $chart_name"
      FAILED=1
      continue
    fi
  fi
  if ! helm lint "$chart" >/dev/null; then
    echo "ERROR: helm lint failed for $chart_name"
    FAILED=1
  fi
  if ! helm template "$chart_name" "$chart" --namespace kb-system > "$TMP_ROOT/rendered.yaml"; then
    echo "ERROR: helm template failed for $chart_name"
    FAILED=1
  else
    if ! python3 - "$TMP_ROOT/rendered.yaml" <<'PY'
import sys, yaml
try:
    with open(sys.argv[1]) as f:
        docs = [d for d in yaml.safe_load_all(f) if d]
except yaml.composer.ComposerError as e:
    if 'duplicate anchor' in str(e):
        print(f"warning: duplicate YAML anchor in rendered manifest: {e}")
        sys.exit(0)
    raise
assert docs, "helm template produced no documents"
for d in docs:
    assert isinstance(d, dict) and d.get("apiVersion") and d.get("kind"), f"invalid document: {d!r}"
PY
    then
      echo "ERROR: rendered YAML is invalid for $chart_name"
      FAILED=1
    fi
  fi
done <<< "$CHARTS"

if [[ "$FAILED" -ne 0 ]]; then
  echo "Cluster chart validation failed." >&2
  exit 1
fi
echo "Validation passed for $COUNT cluster chart(s)."
