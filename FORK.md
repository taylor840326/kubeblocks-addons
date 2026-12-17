# KubeBlocks Addons Fork (0.9.x / 1.0.x)

This repository is the `taylor840326/kubeblocks-addons` fork that keeps
KubeBlocks 0.9.x and 1.0.x compatible addon charts in two long-lived branches:

| Branch | KubeBlocks channel | Chart location |
| --- | --- | --- |
| `release-0.9` | `>=0.9.0, <1.0.0` | GitHub release tag `charts-0.9` |
| `release-1.0` | `>=1.0.0, <1.1.0` | GitHub release tag `charts-1.0` |

Charts from newer upstream branches that require KubeBlocks `>=1.2.0` are
intentionally not included.

## Custom TiKV addon

`addons/tikv` deploys PD + TiKV without TiDB and supports both of these modes:

- **Non-hostNetwork (default)**: the Cluster runs with pod networking and the
  PD/TiKV services are used inside Kubernetes.
- **hostNetwork** with dynamic host ports: add the annotation
  `kubeblocks.io/host-network: "pd,tikv"` on the Cluster. The chart declares
  `spec.hostNetwork.containerPorts` on the ComponentDefinitions, resolves the
  allocated ports through `hostNetworkVarRef`, and configures PD/TiKV to
  advertise the node IP (`status.hostIP`). One PD and one TiKV pod per node;
  use node labels/taints or anti-affinity for multi-replica deployments.

Supported TiKV releases: `7.5.8` and `8.5.8` (multi-arch images from Docker Hub).
The cluster chart defaults TiKV memory to `4Gi`, because TiKV 8.5.8 is
OOMKilled with `2Gi` during startup on a single-node test cluster.

## Using with kbcli

Both branches publish classic addon charts and a matching set of cluster charts
for `kbcli cluster create`:

- addon charts: `<addon>-<version>.tgz`
- cluster charts: `<addon>-cluster-<version>.tgz` (for example
  `tikv-cluster-1.0.0.tgz`, `redis-cluster-1.0.3.tgz`)
- a Helm repository index: `index.yaml`

They are uploaded to the branch release tag (`charts-0.9` or `charts-1.0`).
`kbcli addon index add` consumes the addon `Addon` YAMLs from
`taylor840326/block-index`, and `kbcli addon install` also needs the matching
cluster chart repository:

```bash
# 1. Register the forked addon index
kbcli addon index add fork-index https://github.com/taylor840326/block-index.git
kbcli addon index update fork-index

# 2. Install the TiKV addon and register the `tikv` cluster type.
#    The cluster chart repository must point at the GitHub release tag.
kbcli addon install tikv --index fork-index --version 1.0.0 \
  --cluster-chart-repo https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-1.0

# 3. Create a TiKV + PD cluster. Schema defaults apply when flags are omitted
#    (PD 0.5C/1Gi/10Gi, TiKV 1C/4Gi/10Gi, version 7.5.8).
kbcli cluster create tikv my-tikv -n my-ns

# 8.5.8 with hostNetwork enabled on a single-node test cluster
kbcli cluster create tikv my-tikv -n my-ns --version 8.5.8 \
  --host-network-enabled --pd.storage-class-name local-path \
  --tikv.storage-class-name local-path
```

For KubeBlocks `0.9.x`, use `--version 0.9.0 --cluster-chart-repo .../charts-0.9`
with a `0.9.x` cluster chart release. The cluster chart version is independent
from the addon chart version (for example TiKV `0.9.0` addon and cluster chart,
Redis `1.0.4` addon and `1.0.3` cluster chart).

## CI

`.github/workflows/fork-ci.yml` runs on pushes/PRs to `release-0.9` and
`release-1.0`:

- validates changed addon charts with `helm lint` / `helm template`
- validates rendered YAML structure
- runs `shellcheck -S error` on changed addon scripts

The helper scripts are in `hack/ci/`:
- `validate-addons.sh` (`CHANNEL=0.9|1.0`, `CHART_DIRS`, `ALL_CHARTS=1`)
- `package-addons.sh` (packages charts into `dist/`, writes a sha256 manifest)

## Automatic releases

`.github/workflows/fork-release.yml` runs on pushes to the two release branches.
When an addon chart or cluster chart changes, it:

1. resolves Helm dependencies in a temporary copy (`kblib` for 1.0.x, prebuilt
   once per run for speed),
2. packages the changed addon chart(s) and the matching cluster chart(s)
   (cluster charts from `addons-cluster/`; their chart versions are aligned
   with the matching addon chart version when published),
3. uploads the tarballs and a regenerated `index.yaml` to the branch rolling
   release tag (`charts-0.9` or `charts-1.0`) with
   `gh release upload --clobber`.

The deterministic chart URLs are:

```
https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-<channel>/<chart>-<version>.tgz
https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-<channel>/<addon>-cluster-<version>.tgz
https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-<channel>/index.yaml
```

The cluster chart repository URL to pass to `kbcli addon install
--cluster-chart-repo` is the release download directory:

```
https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-1.0
https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-0.9
```

`workflow_dispatch` supports `all_charts=true` to publish every chart in a
branch (use this for the initial bootstrap or after adding a chart).

## Index synchronization

The `taylor840326/block-index` repository builds its `addons/` entries from the
two branches of this fork. If the optional `INDEX_REPO_TOKEN` secret
(fine-grained PAT with `contents: write` on `taylor840326/block-index`) is
configured in this repository, a release triggers the index workflow through
`repository_dispatch`. Without the secret, `block-index` still syncs
automatically on its schedule.
