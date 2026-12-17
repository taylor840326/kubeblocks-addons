#!/usr/bin/env bash
# Lint, render and statically check changed addon charts (or all with ALL_CHARTS=1).
# Requires: helm, python3 (for YAML parsing), optional shellcheck.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=hack/ci/common.sh
source "$SCRIPT_DIR/common.sh"

CHANNEL="$(kb_channel "${CHANNEL:-${GITHUB_REF_NAME:-}}")"
echo "Channel: $CHANNEL"
ADDONS_LIST="$(kb_select_charts || true)"

if [[ -z "$ADDONS_LIST" ]]; then
  echo "No addon charts changed; nothing to validate."
  exit 0
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

FAILED=0
COUNT=0
while IFS= read -r addon; do
  [[ -n "$addon" ]] || continue
  unset IFS
  src="$REPO_ROOT/addons/$addon"
  if [[ ! -d "$src" ]]; then
    echo "skip $addon (directory removed)"
    continue
  fi
  if ! kb_is_addon_chart "$src"; then
    echo "skip $addon (library chart or no Chart.yaml)"
    continue
  fi

  echo "==> validate addon: $addon"
  COUNT=$((COUNT + 1))
  work="$TMP_ROOT/$addon"
  mkdir -p "$work"
  kb_prepare_chart_copy "$addon" "$work"
  chart="$work/addons/$addon"

  if ! python3 - "$chart/Chart.yaml" "$addon" <<'PY'
import sys, yaml
with open(sys.argv[1]) as f:
    c = yaml.safe_load(f) or {}
name = c.get("name")
version = c.get("version")
assert name, "Chart.yaml missing name"
assert str(name) == sys.argv[2], f"Chart name {name!r} does not match directory {sys.argv[2]!r}"
assert version, "Chart.yaml missing version"
PY
  then
    echo "ERROR: invalid Chart.yaml in $addon"; FAILED=1; continue
  fi

  if grep -qE '^dependencies:' "$chart/Chart.yaml"; then
    if ! helm dependency build "$chart" >/dev/null; then
      echo "ERROR: helm dependency build failed for $addon"; FAILED=1; continue
    fi
  fi

  if ! helm lint "$chart" >/dev/null; then
    echo "ERROR: helm lint failed for $addon"; FAILED=1
  fi

  if ! helm template "$addon" "$chart" --namespace kb-system > "$work/rendered.yaml"; then
    echo "ERROR: helm template failed for $addon"; FAILED=1
  else
    if ! python3 - "$work/rendered.yaml" <<'PY'
import sys, yaml
try:
    with open(sys.argv[1]) as f:
        docs = [d for d in yaml.safe_load_all(f) if d]
except yaml.composer.ComposerError as e:
    if 'duplicate anchor' in str(e):
        # Some upstream charts render duplicate YAML anchors (accepted by Helm/kube).
        print(f"warning: duplicate YAML anchor in rendered manifest: {e}")
        sys.exit(0)
    raise
assert docs, "helm template produced no documents"
for d in docs:
    assert isinstance(d, dict) and d.get("apiVersion") and d.get("kind"), f"invalid document: {d!r}"
PY
    then
      echo "ERROR: rendered YAML is invalid for $addon"; FAILED=1
    fi
  fi

  if [[ -d "$chart/scripts" ]]; then
    if command -v shellcheck >/dev/null 2>&1; then
      find "$chart/scripts" -name '*.sh' -type f | sort | while IFS= read -r script; do
        if ! shellcheck -S error "$script"; then
          echo "ERROR: shellcheck failed for $script"
          exit 1
        fi
      done || FAILED=1
    else
      echo "note: shellcheck not installed; skipping shell syntax checks"
    fi
  fi
done <<< "$ADDONS_LIST"

if [[ "$FAILED" -ne 0 ]]; then
  echo "Validation failed." >&2
  exit 1
fi
echo "Validation passed for $COUNT addon(s)."
