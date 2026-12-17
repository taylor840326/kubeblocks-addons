#!/bin/bash

set -eo pipefail

# shellcheck source=common.sh
# shellcheck disable=SC1091
. "${TIDB_SCRIPTS_DIR:-/scripts}/common.sh"

tikv_member_leave_diagnose_not_ready() {
    local phase="$1"
    local context="$2"
    local retry_safe="$3"
    {
        echo "tikv memberLeave diagnosis:"
        echo "  action: tikv-member-leave"
        echo "  phase: $phase"
        echo "  target: ${TIKV_ADDRESS:-<unset>}"
        echo "  $context"
        echo "  next-retry-safe: $retry_safe"
    } >&2
}

pd_ctl() {
    # shellcheck disable=SC2086,SC2154
    /pd-ctl -u "$scheme://$PD_ADDRESS" $extraArg "$@"
}

read_store_state() {
    local output
    local state

    if ! output=$(pd_ctl store); then
        tikv_member_leave_diagnose_not_ready \
            "store-probe-failed" "pd-ctl could not list stores" "no"
        return 1
    fi

    if ! state=$(printf '%s\n' "$output" | jq -er --arg address "$TIKV_ADDRESS" \
        '[.stores[]? | select(.store.address == $address) | .store.state_name][0] // "Absent"'); then
        tikv_member_leave_diagnose_not_ready \
            "store-probe-invalid" "pd-ctl returned an invalid store document" "no"
        return 1
    fi

    printf '%s\n' "$state"
}

delete_store() {
    local output

    if ! output=$(pd_ctl store delete addr "$TIKV_ADDRESS" 2>&1); then
        tikv_member_leave_diagnose_not_ready \
            "delete-rejected" "pd-ctl rejected store deletion: $output" "no"
        return 1
    fi
    if [ "$output" != "Success!" ]; then
        tikv_member_leave_diagnose_not_ready \
            "delete-rejected" "unexpected delete response: $output" "no"
        return 1
    fi
}

remove_tombstone() {
    local output

    if ! output=$(pd_ctl store remove-tombstone 2>&1); then
        tikv_member_leave_diagnose_not_ready \
            "remove-tombstone-rejected" "pd-ctl rejected tombstone removal: $output" "no"
        return 1
    fi
    if [ "$output" != "Success!" ]; then
        tikv_member_leave_diagnose_not_ready \
            "remove-tombstone-rejected" "unexpected remove-tombstone response: $output" "no"
        return 1
    fi
}

resolve_host_ipv4() {
    local host="$1"
    local ip=""

    if command -v getent >/dev/null 2>&1; then
        ip=$(getent ahostsv4 "$host" 2>/dev/null | awk 'NR==1 {print $1}') || true
    fi
    if [[ ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && command -v nslookup >/dev/null 2>&1; then
        ip=$(nslookup "$host" 2>/dev/null | awk '
            /^Name:/ { found=1; next }
            found && /^Address/ {
                line=$0
                sub(/^.*Address[^:]*: */, "", line)
                sub(/#.*/, "", line)
                split(line, fields, " ")
                if (fields[1] ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {
                    print fields[1]
                    exit
                }
            }') || true
    fi
    echo "$ip"
}

resolve_tikv_address() {
    local ip=""

    if ! is_host_network; then
        # Normal mode: TiKV advertises its headless-service FQDN.
        echo "${KB_LEAVE_MEMBER_POD_FQDN}:${TIKV_PEER_PORT:-20160}"
        return 0
    fi

    # In hostNetwork mode the pod IP equals the node IP. If the action runs on
    # the leaving pod itself we already know the node IP via the downward API.
    if [[ -n "${NODE_IP:-}" && "${KB_LEAVE_MEMBER_POD_NAME:-}" == "$(pod_name)" ]]; then
        echo "${NODE_IP}:${TIKV_PEER_PORT:-20160}"
        return 0
    fi

    # Otherwise resolve the leaving pod's headless-service FQDN. With
    # hostNetwork enabled its A record is the node IP, which is exactly what
    # TiKV registered in PD as its store address.
    ip=$(resolve_host_ipv4 "$KB_LEAVE_MEMBER_POD_FQDN")
    if [[ ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        return 1
    fi
    echo "${ip}:${TIKV_PEER_PORT:-20160}"
}

run_tikv_member_leave() {
    local state

    if [ -z "${KB_LEAVE_MEMBER_POD_FQDN:-}" ]; then
        tikv_member_leave_diagnose_not_ready \
            "invalid-input" "KB_LEAVE_MEMBER_POD_FQDN is empty" "no"
        return 1
    fi
    if [ -z "${PD_ADDRESS:-}" ]; then
        tikv_member_leave_diagnose_not_ready \
            "invalid-input" "PD_ADDRESS is empty" "no"
        return 1
    fi

    set_component_tls_variables
    if ! TIKV_ADDRESS=$(resolve_tikv_address); then
        tikv_member_leave_diagnose_not_ready \
            "resolve-failed" "could not resolve ${KB_LEAVE_MEMBER_POD_FQDN} to its node IP" "yes"
        return 1
    fi

    if ! state=$(read_store_state); then
        return 1
    fi

    case "$state" in
        Absent)
            echo "tikv store $TIKV_ADDRESS is already absent"
            return 0
            ;;
        Up)
            if ! delete_store; then
                return 1
            fi
            if ! state=$(read_store_state); then
                return 1
            fi
            ;;
        Offline|Tombstone)
            ;;
        *)
            tikv_member_leave_diagnose_not_ready \
                "store-state-invalid" "unexpected store state: $state" "no"
            return 1
            ;;
    esac

    case "$state" in
        Absent)
            echo "member leave success"
            return 0
            ;;
        Offline)
            tikv_member_leave_diagnose_not_ready \
                "store-offline" "store is draining regions" "yes"
            return 1
            ;;
        Tombstone)
            if ! remove_tombstone; then
                return 1
            fi
            if ! state=$(read_store_state); then
                return 1
            fi
            if [ "$state" = "Absent" ]; then
                echo "member leave success"
                return 0
            fi
            tikv_member_leave_diagnose_not_ready \
                "tombstone-still-present" "store state after removal: $state" "yes"
            return 1
            ;;
        *)
            tikv_member_leave_diagnose_not_ready \
                "store-state-invalid" "unexpected store state after deletion: $state" "no"
            return 1
            ;;
    esac
}

# This is magic for shellspec. The production action executes the function;
# shellspec only sources the definitions.
${__SOURCED__:+false} : || return 0

run_tikv_member_leave
