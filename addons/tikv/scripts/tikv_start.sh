#!/bin/bash

set -exo pipefail

# shellcheck source=common.sh
. /scripts/common.sh

POD_NAME=$(pod_name)
TIKV_PEER_PORT=${TIKV_PEER_PORT:-20160}
TIKV_STATUS_PORT=${TIKV_STATUS_PORT:-20180}

set_component_tls_variables

if is_host_network; then
    if [[ -z "${NODE_IP:-}" ]]; then
        echo "NODE_IP not set (hostNetwork mode requires the downward API status.hostIP)"
        exit 1
    fi
    ADVERTISE_ADDR="${NODE_IP}:${TIKV_PEER_PORT}"
else
    if [[ -n "${TIKV_COMPONENT_NAME:-}" && -n "${DOMAIN:-}" ]]; then
        ADVERTISE_ADDR="${POD_NAME}.${TIKV_COMPONENT_NAME}-headless.${DOMAIN}:${TIKV_PEER_PORT}"
    elif [[ -n "${KB_POD_FQDN:-}" ]]; then
        ADVERTISE_ADDR="${KB_POD_FQDN}${CLUSTER_DOMAIN:-.cluster.local}:${TIKV_PEER_PORT}"
    else
        echo "cannot determine TiKV advertise address"
        exit 1
    fi
fi

echo "start tikv, advertise-addr=${ADVERTISE_ADDR}..."

exec /tikv-server --pd="${scheme}://${PD_ADDRESS}" \
    --data-dir=/var/lib/tikv \
    --addr="0.0.0.0:${TIKV_PEER_PORT}" \
    --advertise-addr="${ADVERTISE_ADDR}" \
    --status-addr="0.0.0.0:${TIKV_STATUS_PORT}" \
    --config=/etc/tikv/tikv.toml
