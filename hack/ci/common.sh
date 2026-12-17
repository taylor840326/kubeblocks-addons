#!/usr/bin/env bash
# Shared helpers for fork CI scripts. Sourced, not executed directly.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Resolve the KubeBlocks release channel for the current branch/ref.
# release-0.9 -> 0.9, release-1.0 -> 1.0
kb_channel() {
  local ref="${1:-${GITHUB_REF_NAME:-}}"
  case "$ref" in
    release-0.9|0.9) echo "0.9" ;;
    release-1.0|1.0) echo "1.0" ;;
    *)
      echo "Unsupported branch/ref '$ref' (expected release-0.9 or release-1.0)" >&2
      return 1
      ;;
  esac
}

# Print addon directory names (not paths) touched by the requested revision range.
# The caller may override with CHART_DIRS (space/newline separated) or ALL_CHARTS=1.
kb_select_charts() {
  if [[ "${ALL_CHARTS:-}" == "1" ]]; then
    find "$REPO_ROOT/addons" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort
    return 0
  fi

  if [[ -n "${CHART_DIRS:-}" ]]; then
    printf '%s\n' $CHART_DIRS | sort -u
    return 0
  fi

  local base="${BASE_REF:-}"
  local changed=""
  if [[ -n "$base" && ! "$base" =~ ^0+$ ]] && git -C "$REPO_ROOT" rev-parse --verify "$base^{commit}" >/dev/null 2>&1; then
    changed="$(git -C "$REPO_ROOT" diff --name-only "$base" HEAD -- 'addons/' 2>/dev/null || true)"
  elif git -C "$REPO_ROOT" rev-parse --verify 'HEAD^' >/dev/null 2>&1; then
    changed="$(git -C "$REPO_ROOT" diff-tree --no-commit-id --name-only -r HEAD -- 'addons/' 2>/dev/null || true)"
  fi

  if [[ -z "$changed" ]]; then
    return 0
  fi
  # Documentation-only changes (e.g. auto-generated addon README updates)
  # do not require chart lint/template validation.
  printf '%s\n' "$changed" \
    | awk -F/ '$1 == "addons" && NF >= 3 && $0 !~ /\.md$/ { print $2 }' \
    | sort -u
}

# True when a chart qualifies as an addon (not a Helm library chart).
kb_is_addon_chart() {
  local chart_dir="$1"
  local chart_yaml="$chart_dir/Chart.yaml"
  [[ -f "$chart_yaml" ]] || return 1
  ! grep -qE '^type:[[:space:]]*library[[:space:]]*$' "$chart_yaml"
}

# Make an isolated copy of the addon tree so helm dependency build never dirties
# the checked-out repository (some upstream charts use file://../kblib).
kb_prepare_chart_copy() {
  local addon="$1" tmp_root="$2"
  mkdir -p "$tmp_root/addons"
  cp -R "$REPO_ROOT/addons/$addon" "$tmp_root/addons/$addon"
  if [[ -d "$REPO_ROOT/addons/kblib" ]]; then
    cp -R "$REPO_ROOT/addons/kblib" "$tmp_root/addons/kblib"
  fi
  if [[ -d "$REPO_ROOT/addons-cluster/kblib" ]]; then
    mkdir -p "$tmp_root/addons-cluster"
    cp -R "$REPO_ROOT/addons-cluster/kblib" "$tmp_root/addons-cluster/kblib"
  fi
}

kb_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}
