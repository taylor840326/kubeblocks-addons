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
When an addon chart changes, it:

1. builds Helm dependencies in a temporary copy (`kblib` for 1.0.x),
2. packages the changed chart(s),
3. uploads the tarballs to the branch rolling release tag (`charts-0.9` or
   `charts-1.0`) with `gh release upload --clobber`.

The deterministic chart URLs are:

```
https://github.com/taylor840326/kubeblocks-addons/releases/download/charts-<channel>/<chart>-<version>.tgz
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
