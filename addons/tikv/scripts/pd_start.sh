#!/bin/bash

# reference: tidb-operator's start script
# https://github.com/pingcap/tidb-operator/blob/master/pkg/manager/member/startscript/v2/pd_start_script.go

set -exo pipefail

# shellcheck source=common.sh
. /scripts/common.sh

POD_NAME=$(pod_name)
PD_CLIENT_PORT=${PD_CLIENT_PORT:-2379}
PD_PEER_PORT=${PD_PEER_PORT:-2380}
DATA_DIR="/var/lib/pd"

get_replica_fqdns() {
    if [[ -n "${PD_POD_FQDN_LIST:-}" ]]; then
        echo "${PD_POD_FQDN_LIST}" | tr ',' '\n'
        return 0
    fi
    local domain="${DOMAIN:-${KB_NAMESPACE:-}.svc.cluster.local}"
    local subdomain="${KB_CLUSTER_COMP_NAME}-headless"
    local pod
    for pod in $(echo "${KB_POD_LIST:-}" | tr ',' ' '); do
        echo "${pod}.${subdomain}.${domain}"
    done
}

current_pod_fqdn() {
    local replicas
    replicas=$(get_replica_fqdns)
    local fqdn
    fqdn=$(echo "$replicas" | grep -E "^${POD_NAME}\." || true)
    if [[ -n "$fqdn" ]]; then
        echo "$fqdn"
        return 0
    fi
    if [[ -n "${KB_POD_FQDN:-}" ]]; then
        echo "${KB_POD_FQDN}${CLUSTER_DOMAIN:-.cluster.local}"
        return 0
    fi
    echo "${POD_NAME}.${KB_CLUSTER_COMP_NAME}-headless.${DOMAIN:-${KB_NAMESPACE:-}.svc.cluster.local}"
}

leader_pod_name() {
    echo "${PD_LEADER_POD_NAME:-${KB_LEADER:-}}"
}

set_join_args() {
    # The /join detection is from tidb-operator's script.
    # Normally when a pod restarts, pd reads cluster info from its persistent storage,
    # and does not need --join args. So I suppose this is for the circumstance that
    # a pod fails when during the cluster joining process.
    if [[ -f $DATA_DIR/join ]]; then
        echo "restarted pod, join cluster"
        join=$(cat "$DATA_DIR/join" | tr "," "\n" | awk -F'=' '{print $2}' | tr "\n" ",")
        join=${join%,}
        ARGS="${ARGS} --join=${join}"
    elif [[ ! -d $DATA_DIR/member/wal ]]; then
        echo "first started pod"
        replicas=$(get_replica_fqdns)
        leader_name=$(leader_pod_name)
        if [[ -n $leader_name ]]; then
            echo "query member list from leader"
            leader_fqdn=$(echo "$replicas" | grep -E "^${leader_name}\." || true)
            if [[ -z "$leader_fqdn" ]]; then
                echo "cannot find leader pod ${leader_name} in replica list"
                exit 1
            fi
            # shellcheck disable=SC2086
            members=$(/pd-ctl --pd "$scheme://$leader_fqdn:$PD_CLIENT_PORT" $extraArg member | jq -r '.members[] | .name')
            if echo "$members" | grep -q "$POD_NAME"; then
                echo "current pod already in cluster, delete member first"
                # shellcheck disable=SC2086
                res=$(/pd-ctl --pd "$scheme://$leader_fqdn:$PD_CLIENT_PORT" $extraArg member delete name "$POD_NAME")
                if [[ $res != "Success!" ]]; then
                    exit 1
                fi
            fi

            echo "joining an existing cluster"
            join=""
            for replica in $replicas; do
                # join address should be client url, otherwise join will fail when cluster tls is enabled
                # https://github.com/tikv/pd/issues/1682
                join="${join}$scheme://$replica:$PD_CLIENT_PORT,"
            done
            join=${join%,}
            ARGS="${ARGS} --join=${join}"
        else
            echo "initializing a cluster"
            PEERS=""
            for replica in $replicas; do
                name=$(echo "$replica" | cut -d "." -f 1)
                PEERS="$PEERS$name=$scheme://$replica:$PD_PEER_PORT,"
            done
            PEERS=${PEERS%,}
            ARGS="${ARGS} --initial-cluster=${PEERS}"
        fi
    fi
    # restarted pod (also a initial cluster) doesn't need --join or --initial-cluster args
}

# This is magic for shellspec ut framework.
# Sometime, functions are defined in a single shell script.
# You will want to test it. but you do not want to run the script.
# When included from shellspec, __SOURCED__ variable defined and script
# end here. The script path is assigned to the __SOURCED__ variable.
${__SOURCED__:+false} : || return 0

set_component_tls_variables
cat /etc/pd/pd.toml

MY_PEER=$(current_pod_fqdn)
if [[ -z "$MY_PEER" ]]; then
    echo "cannot determine current pod FQDN"
    exit 1
fi

if is_host_network; then
    if [[ -z "${NODE_IP:-}" ]]; then
        echo "NODE_IP not set (hostNetwork mode requires the downward API status.hostIP)"
        exit 1
    fi
    ADVERTISE_CLIENT_URLS="$scheme://$NODE_IP:$PD_CLIENT_PORT"
else
    ADVERTISE_CLIENT_URLS="$scheme://$MY_PEER:$PD_CLIENT_PORT"
fi

ARGS="--name=$POD_NAME \
    --data-dir=$DATA_DIR \
    --peer-urls=$scheme://0.0.0.0:$PD_PEER_PORT \
    --advertise-peer-urls=$scheme://$MY_PEER:$PD_PEER_PORT \
    --client-urls=$scheme://0.0.0.0:$PD_CLIENT_PORT \
    --advertise-client-urls=$ADVERTISE_CLIENT_URLS \
    --config=/etc/pd/pd.toml"

set_join_args
# shellcheck disable=SC2086
# exec args does not need to be quoted
exec /pd-server ${ARGS}
