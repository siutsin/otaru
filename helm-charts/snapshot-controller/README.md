# snapshot-controller

This chart vendors the official Kubernetes CSI snapshot CRDs and deploys the matching snapshot controller when `controller.enabled` is true (off while no snapshots exist).

Update the CRDs after changing `appVersion` in `Chart.yaml`:

```shell
make
```
