#!/bin/bash

set_component_tls_variables() {
    scheme="http"
    local pdPort="${PD_CLIENT_PORT:-2379}"
    pdAddr="http://127.0.0.1:${pdPort}"
    extraArg=""
    if [[ "${KB_ENABLE_TLS_BETWEEN_COMPONENTS:-false}" == "true" ]]; then
        scheme="https"
        pdAddr="https://127.0.0.1:${pdPort}"
        extraArg="--cacert /etc/pki/cluster-tls/ca.pem --cert /etc/pki/cluster-tls/cert.pem --key /etc/pki/cluster-tls/key.pem"
    fi
}

# In hostNetwork mode the pod IP is the node IP; in normal mode they differ.
# This allows the same scripts to support both deployment modes.
is_host_network() {
    [[ -n "${NODE_IP:-}" && -n "${POD_IP:-}" && "${NODE_IP}" == "${POD_IP}" ]]
}

pod_name() {
    echo "${CURRENT_POD_NAME:-${KB_POD_NAME:-${HOSTNAME}}}"
}
