# Kyverno policy exceptions: fields no policy validates

Date: 2026-12-10, seccomp notes updated 2026-12-12. Source: cluster security
review, 2026-12-09. Live specs re-checked 2026-12-10; every entry below matched
the live spec. The kubelet seccomp default is on for all six nodes since
2026-12-12. It writes nothing into pod specs, so the seccomp Deny policy still
needs the profile in the spec.

## Why this list exists

No Kyverno policy in this estate validates `hostNetwork`, `hostPID`,
`hostPath`, `shareProcessNamespace`, capability adds, or the `privileged`
flag. A `PolicyException` object names a policy, so an exception against a
validation that does not exist exempts nothing. The exceptions for those
fields live here as a dated list, not as `PolicyException` objects.

## What this list does not cover

The three field policies (`require-seccomp-profile`, `require-run-as-non-root`,
`require-read-only-root`) do have per-field `PolicyException` objects: 45 in
total (8 seccomp, 21 run-as-non-root, 16 read-only-root), indexed
below. This list records only the fields no policy
validates. One workload can appear in both records. Where it
does, this list names only the unvalidated field, and the `PolicyException`
record covers the validated one. For example, the falco main container has its
capability adds and hostPaths here, while its Unconfined seccomp profile and
root user are in PR #4839; longhorn-csi-plugin has its `SYS_ADMIN` add,
hostPaths, and privileged flag here, while its Unconfined profile, root user,
and writable root filesystem are in PR #4839.

`blocky`, `httpbin`, and `coredns` need no `PolicyException` for their
`NET_BIND_SERVICE` add: the policy requires drop `ALL`, which all three
satisfy. The add is recorded below because no policy validates capability
adds.

## hostNetwork

| Namespace      | Workload                                      | Reason                                                                                 | Status   |
| -------------- | --------------------------------------------- | -------------------------------------------------------------------------------------- | -------- |
| metallb-system | DaemonSet metallb-speaker                     | ARP and NDP announcements must go out on the node interfaces.                          | standing |
| monitoring     | DaemonSet monitoring-prometheus-node-exporter | Needs the host network namespace to report host interfaces and serve on hostPort 9100. | standing |

## hostPID

None. Node-exporter reads host processes through its read-only `/proc`
mount, so it runs without the host PID namespace.

## hostPath

| Namespace             | Workload                                                                | Paths                                                                                                                                                                                                          | Reason                                                                                                                                                            | Status   |
| --------------------- | ----------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| monitoring            | DaemonSet monitoring-prometheus-node-exporter                           | `/proc`, `/sys`, `/` (all read-only)                                                                                                                                                                           | Needs host `/proc`, `/sys`, and `/` for host metrics.                                                                                                             | standing |
| generic-device-plugin | DaemonSet generic-device-plugin                                         | `/var/lib/kubelet/device-plugins` (read-write), `/dev/dri` (read-only)                                                                                                                                         | Must create its registration socket in the root-owned kubelet device-plugins directory and read the DRI device node.                                              | standing |
| falco                 | DaemonSet falco                                                         | `/var/run`, `/run/podman`, `/run/host-containerd`, `/run/containerd`, `/run/crio`, `/run/k3s/containerd`, `/boot`, `/lib/modules`, `/usr`, `/etc`, `/sys/kernel`, `/proc`                                      | Reads host runtime state, kernel modules, `/proc`, and `/etc` to detect threats.                                                                                  | standing |
| longhorn-system       | DaemonSet longhorn-csi-plugin                                           | `/var/lib/kubelet/plugins/kubernetes.io/csi`, `/var/lib/kubelet/plugins_registry`, `/var/lib/kubelet/plugins/driver.longhorn.io`, `/var/lib/kubelet/pods`, `/dev`, `/proc`, `/sys`, `/lib/modules` (read-only) | Mounts volumes into `/var/lib/kubelet/pods`, formats filesystems, handles LUKS unlocks, and accesses host devices.                                                | standing |
| longhorn-system       | instance-manager (11 pods, one template)                                | `/` mounted at `/host`, `/var/lib/longhorn/engine-binaries`, `/var/lib/longhorn/metadata`, `/var/lib/longhorn/unix-domain-socket`, `/var/lib/longhorn/logs`                                                    | Runs the engine and replica processes for every volume on its node: mounts filesystems, runs iSCSI and tgt, unlocks LUKS volumes, and works across the host root. | standing |
| longhorn-system       | DaemonSet longhorn-manager                                              | `/boot` (read-only), `/dev`, `/proc` (read-only), `/etc` (read-only), `/var/lib/longhorn`                                                                                                                      | Inspects host disks via `/dev`, reads `/proc` and `/etc`, and manages iSCSI and volume state.                                                                     | standing |
| longhorn-system       | DaemonSet engine-image-ei-2f3240cb                                      | `/var/lib/longhorn/engine-binaries/docker.io-longhornio-longhorn-engine-v1.13.0` mounted at `/data`                                                                                                            | Holds the engine binaries on the host path for the instance-managers.                                                                                             | standing |
| longhorn-system       | DaemonSet engine-image-ei-4fd85ddc                                      | `/var/lib/longhorn/engine-binaries/docker.io-longhornio-longhorn-engine-v1.13.1` mounted at `/data`                                                                                                            | Holds the engine binaries on the host path for the instance-managers.                                                                                             | standing |
| longhorn-system       | CronJob backup                                                          | `/var/lib/longhorn/engine-binaries`                                                                                                                                                                            | Reads and executes engine binaries from the root-owned host path.                                                                                                 | standing |
| longhorn-system       | Deployments csi-attacher, csi-provisioner, csi-resizer, csi-snapshotter | `/var/lib/kubelet/plugins/driver.longhorn.io`                                                                                                                                                                  | The CSI plugin socket mount, inherent to CSI.                                                                                                                     | standing |
| kube-system           | DaemonSet istio-cni-node                                                | `/var/lib/rancher/k3s/data/cni`, `/proc` (read-only), `/var/run/ztunnel`, `/var/lib/rancher/k3s/agent/etc/cni/net.d`, `/var/run/istio-cni`, `/var/run/netns`                                                   | Installs CNI binaries to the host, writes net.d configs, and enters pod network namespaces via `/proc`.                                                           | standing |
| istio-system          | DaemonSet ztunnel                                                       | `/var/run/ztunnel`                                                                                                                                                                                             | Ztunnel socket directory, shared with istio-cni-node.                                                                                                             | standing |
| monitoring            | DaemonSet monitoring-fluent-bit                                         | `/var/log` (read-only), `/etc/machine-id` (read-only)                                                                                                                                                          | Reads the node's container logs. Proven 2026-10-13: a non-root user could not read the root-owned logs and ingestion stopped silently.                            | standing |

## shareProcessNamespace

| Namespace | Workload                         | Reason                                                                                                                                        | Status                                                                       |
| --------- | -------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| teslamate | CronJob teslamate-verify-pg-dump | `shareProcessNamespace: true` so the verify container can `pkill` the sidecar postmaster across the shared PID namespace (proven 2026-08-27). | temporary: remove when the verify job drops the sidecar postmaster and pkill |

## Capability adds

| Namespace       | Workload                                                                          | Container           | Adds                                                              | Reason                                                                                                                                                                                                       | Status                                                                       |
| --------------- | --------------------------------------------------------------------------------- | ------------------- | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------- |
| falco           | DaemonSet falco                                                                   | falco               | `BPF`, `SYS_RESOURCE`, `PERFMON`, `SYS_PTRACE`                    | Documented least-privileged set for the modern eBPF driver; it cannot drop `ALL` while keeping `BPF`.                                                                                                        | standing                                                                     |
| istio-system    | DaemonSet ztunnel                                                                 | istio-proxy         | `NET_ADMIN`, `SYS_ADMIN`, `NET_RAW`                               | TPROXY and setsockopt (`NET_ADMIN`), setns into pod network namespaces (`SYS_ADMIN`), raw and packet sockets (`NET_RAW`).                                                                                    | standing                                                                     |
| kube-system     | DaemonSet istio-cni-node                                                          | install-cni         | `NET_ADMIN`, `NET_RAW`, `SYS_PTRACE`, `SYS_ADMIN`, `DAC_OVERRIDE` | Installs CNI binaries to the host, writes net.d configs, enters pod network namespaces via `/proc`, mutates iptables, and writes hostPaths owned by others.                                                  | standing                                                                     |
| metallb-system  | DaemonSet metallb-speaker                                                         | speaker             | `NET_RAW`                                                         | ARP and NDP announcements.                                                                                                                                                                                   | standing                                                                     |
| longhorn-system | DaemonSet longhorn-csi-plugin                                                     | longhorn-csi-plugin | `SYS_ADMIN`                                                       | Mounts volumes, formats filesystems, and handles LUKS unlocks.                                                                                                                                               | standing                                                                     |
| teslamate       | CronJob teslamate-verify-pg-dump                                                  | verify-pg-dump      | `KILL`                                                            | `pkill` of the sidecar postmaster across the shared PID namespace.                                                                                                                                           | temporary: remove when the verify job drops the sidecar postmaster and pkill |
| teslamate       | CronJob teslamate-verify-pg-dump                                                  | postgres-sidecar    | `CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `SETGID`, `SETUID`             | The stock postgres entrypoint chowns its data dir as root then setuids to the postgres user; without these caps the entrypoint fails (proven 2026-08-25).                                                    | temporary: remove when the sidecar no longer starts as root                  |
| kube-system     | Deployment coredns                                                                | coredns             | `NET_BIND_SERVICE`                                                | UID 65534 needs it to bind port 53. No `PolicyException` needed: satisfies drop `ALL`.                                                                                                                       | standing                                                                     |
| blocky          | Deployment blocky                                                                 | blocky              | `NET_BIND_SERVICE`                                                | The binary has the file capability to bind DNS port 53 as uid 100; dropping it breaks exec with operation not permitted. No `PolicyException` needed: satisfies drop `ALL`.                                  | standing                                                                     |
| httpbin         | Deployment httpbin                                                                | httpbin             | `NET_BIND_SERVICE`                                                | Kept per the chart comment (binary file capability plus the add). No `PolicyException` needed: satisfies drop `ALL`.                                                                                         | standing                                                                     |
| tailscale       | StatefulSet ts-gateway-vip-45sbf (container injected by `exit-guard-policy.yaml`) | exit-guard          | `NET_ADMIN`                                                       | Every 15 seconds writes iptables and ip6tables rules that drop forwarded traffic to private and link-local ranges, so exit-node clients cannot reach private ranges other than the advertised subnet routes. | standing                                                                     |

## Privileged flag

Privileged containers run Unconfined regardless of the seccomp profile
setting, so the kubelet seccomp default changes nothing for them. Six
privileged containers sit among the controller workloads. The instance-manager
pods below are manager-created, outside that count, and privileged as well.

| Namespace       | Workload                                 | Containers                                 | Reason                                                                                                                                | Status   |
| --------------- | ---------------------------------------- | ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| tailscale       | StatefulSet ts-gateway-vip-45sbf         | tailscale, sysctler (init)                 | Subnet router and exit node: creates the WireGuard tun device, sets sysctls, and manages nftables and interfaces.                     | standing |
| longhorn-system | DaemonSet engine-image-ei-2f3240cb       | engine-image-ei-2f3240cb                   | Privileged is baked in by longhorn-manager; the pod holds the engine binaries on the host path.                                       | standing |
| longhorn-system | DaemonSet engine-image-ei-4fd85ddc       | engine-image-ei-4fd85ddc                   | Privileged is baked in by longhorn-manager; the pod holds the engine binaries on the host path.                                       | standing |
| longhorn-system | DaemonSet longhorn-csi-plugin            | node-driver-registrar, longhorn-csi-plugin | The plugin mounts volumes, formats filesystems, handles LUKS unlocks, and accesses host devices.                                      | standing |
| longhorn-system | DaemonSet longhorn-manager               | longhorn-manager                           | Inspects host disks via `/dev`, reads `/proc` and `/etc`, manages iSCSI and volume state, and spawns engine and replica processes.    | standing |
| longhorn-system | instance-manager (11 pods, one template) | instance-manager                           | Runs the engine and replica processes for every volume on its node: mounts filesystems, runs iSCSI and tgt, and unlocks LUKS volumes. | standing |

## Policy-backed exceptions

The source of truth is the YAML, in
`helm-charts/kyverno-policy/templates/`. Each file header gives the reason, and
the match conditions pin each exception to one workload. This index lists every
file with its count, so the full set is reviewed in one place.

| File                                           | Policy                                           | Count | Status                                                      |
| ---------------------------------------------- | ------------------------------------------------ | ----- | ----------------------------------------------------------- |
| `require-seccomp-profile-exception.yaml`       | `require-seccomp-profile`                        | 8     | mixed, see below                                            |
| `require-run-as-non-root-exception.yaml`       | `require-run-as-non-root`                        | 21    | mixed, see below                                            |
| `require-read-only-root-exception.yaml`        | `require-read-only-root`                         | 16    | mixed, see below                                            |
| `require-container-hardening-exception.yaml`   | `require-container-hardening`                    | 6     | mixed, see below                                            |
| `workload-resources-exception.yaml`            | `require-workload-resources`                     | 3     | review at the sweep: generated or third party workloads     |
| `require-image-tag-exception.yaml`             | `require-image-tag`, `disallow-latest-image-tag` | 1     | standing: platform namespaces are not fully owned here      |
| `require-pod-disruption-budget-exception.yaml` | `require-pod-disruption-budget`                  | 1     | standing: generated workloads cannot take a PDB             |
| `require-security-exception.yaml`              | `require-security-policy`                        | 1     | temporary: remove each route when it gains a SecurityPolicy |
| `restrict-apparmor-profiles-exception.yaml`    | `restrict-apparmor-profiles`                     | 1     | temporary: remove when Falco runs RuntimeDefault AppArmor   |

Temporary entries among the per-field exceptions:

| Exception                                  | Remove when                                                                                               |
| ------------------------------------------ | --------------------------------------------------------------------------------------------------------- |
| `teslamate-backup-run-as-non-root`         | aws-cli and curl are baked into the backup image.                                                         |
| `teslamate-backup-read-only-root`          | aws-cli and curl are baked into the backup image and the dump goes to a writable volume.                  |
| `teslamate-verify-pg-dump-run-as-non-root` | The verify job no longer needs the postgres entrypoint setuid and pkill.                                  |
| `teslamate-verify-pg-dump-read-only-root`  | The verify job no longer installs packages at start or restores into the container filesystem.            |
| `longhorn-controllers-seccomp-profile`     | The manager-created Deployment and CronJob templates set RuntimeDefault (`kubectl get`).                  |
| `longhorn-controllers-run-as-non-root`     | Phase 5 lands and live PolicyReports show the controllers pass without it.                                |
| `longhorn-controllers-read-only-root`      | Phase 5 lands and live PolicyReports show the controllers pass without it.                                |
| `longhorn-controllers-container-hardening` | The upstream Longhorn templates drop `ALL` and live PolicyReports show the controllers pass without it.   |
| `longhorn-csi-sidecars-run-as-non-root`    | A non-root CSI sidecar can reach the root-owned plugin socket and live pods pass.                         |
| `longhorn-post-upgrade-seccomp-profile`    | `helm template` of the pinned Longhorn chart shows the post-upgrade Job sets seccomp RuntimeDefault.      |
| `longhorn-post-upgrade-run-as-non-root`    | `helm template` of the pinned chart shows both Jobs set runAsNonRoot with a non-zero UID.                 |
| `longhorn-post-upgrade-read-only-root`     | `helm template` of the pinned chart shows the Job sets readOnlyRootFilesystem.                            |
| `jellyfin-run-as-non-root`                 | Jellyfin's volumes are migrated to a non-root owner and the live pods pass.                               |
| `jellyfin-read-only-root`                  | emptyDir mounts cover the writable paths and a cluster trial shows the pods run read-only.                |
| `verify-pitr-run-as-non-root`              | Each verify-pitr job image has its tools baked in and the job runs as a non-root user.                    |
| `istiod-run-as-non-root`                   | The Istio chart or a values override sets an explicit runAsUser for istiod.                               |
| `inference-run-as-non-root`                | The `/models` volume ownership is migrated and the pod runs non-root with fsGroup and supplementalGroups. |
| `home-assistant-read-only-root`            | The writable paths are on volumes and a cluster trial shows the pod runs read-only.                       |
| `tailscale-operator-read-only-root`        | The Tailscale chart supports an `emptyDir` for the operator.                                              |
| `verify-pitr-read-only-root`               | Each verify-pitr job image has its tools baked in and a writable scratch volume.                          |

`falco-read-only-root`, `istio-cni-node-read-only-root` and
`ts-gateway-read-only-root` are standing: falco adds eBPF capabilities and
writes to the root, istio-cni writes node-level state, and the gateway is
privileged. `metallb-speaker-run-as-non-root` is standing: the speaker needs `NET_RAW`,
which a non-root user loses. `longhorn-ui-read-only-root` is standing: nginx writes `/var/log/nginx` on the
root filesystem. Share-manager, backing-image and support-bundle workloads do
not exist today and need exceptions if RWX volumes, backing images or support
bundles are added. The pre-delete `longhorn-uninstall` Job is covered by the
run-as-non-root exception only, so deleting the longhorn app needs read-only
and seccomp exceptions for it first.

The `istio-cni` chart values and the `ts-gateway` ProxyClass now set
seccompProfile RuntimeDefault, so those two have no seccomp exception. Apart
from the temporary Longhorn entries in the table above, the other seccomp
exceptions are standing, for different reasons: falco runs an explicit
Unconfined profile, longhorn-csi-plugin, instance-manager, engine-image and
longhorn-manager have privileged main containers that ignore the profile, and
ztunnel has no chart setting for a profile and gets RuntimeDefault from the
kubelet default.

Every other per-field exception is standing: the workload needs root, a
writable root filesystem or an Unconfined profile for its function.
`falco-apparmor-profile` is temporary: the Falco chart sets no AppArmor
profile, and apiserver defaulting keys off the mutated Unconfined seccomp
profile and fills AppArmor Unconfined, which the baseline Deny policy then
blocks on pod recreation. Remove it when Falco sets RuntimeDefault AppArmor
and a trial shows detection still works.

Falco rule exceptions live in `helm-charts/falco/values.yaml` under
`rules-exceptions.yaml`, each with a comment that names the benign event.

## Review

Run the sweep after the Deny flips are live and the chart fixes are merged.

1. Check whether each removal condition of the temporary entries holds.
2. Read the live PolicyReports. An exception that matches nothing is stale.
3. Re-check the standing entries against the live specs.
4. Update the date at the top of this file.
