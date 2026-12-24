# proton-mail

Proton Mail MCP wrapper with Bridge in the same pod. `WRITE` lets the
agent organise mail and save drafts. `SEND_TO` is the mailbox's own
address, so the agent can send mail to its owner only. Nothing deletes
mail for good.

Bridge IMAP 1143 and SMTP 1025 stay on pod loopback. Only the
wrapper MCP port is in the Service and route. The wrapper has no
auth of its own. Route auth and mesh policy are the boundary. The
image binds loopback by default, so the deployment sets
`BIND_ADDR=0.0.0.0` for the Service and probes to reach the pod IP.

## Rendered names

Namespace `proton-mail`. Deployment, Service, ServiceAccount,
AuthorizationPolicy and PodDisruptionBudget are all named
`proton-mail`. Workload AuthorizationPolicy
`proton-mail-workload`. HTTPRoute `proton-mail-internal`, SecurityPolicy
`proton-mail-authentication`, ExternalSecret and synced secret
`proton-mail-secrets`, PVC `proton-mail-pvc`, PV
`proton-mail-pv`, Longhorn volume `proton-mail-vol`.
Deployment selector and pod label: `app.kubernetes.io/name:
proton-mail`. Containers: `bridge` and `wrapper`. Wrapper port
8080, named `mcp`, path `/mcp`, host
`agentmail.internal.siutsin.com`.

## Verified Argo and volume settings

Rendered from `argocd/manifest.jsonnet`, checked before merge.
Both Applications, `proton-mail` wave 11 and
`proton-mail-volume` wave 10, have auto-sync on, self-heal on,
prune on, sync options `ServerSideApply=true` and
`CreateNamespace=true`, and finalizer
`resources-finalizer.argocd.argoproj.io`. Deleting either
Application therefore deletes its live resources. Never delete
either Application, the namespace, or the PVC as a rollback step.
The vault decision is the account owner's alone.

Volume chart renders an encrypted `longhorn-crypto-global` RWO
PVC, 5Gi, Longhorn volume with 2 replicas, trim on, backups off
(no backup recurring-job label). PV
`persistentVolumeReclaimPolicy` is `Delete` and there is no keep
annotation, so deleting the PVC or the volume Application
destroys the vault. Reverting the initial merge can prune both
Applications and the PVC, so a merge revert is banned as a
rollback step.

## Scale, kill switch

`replicaCount` in `values.yaml` is the only git scale knob,
default 1. The PDB `minAvailable` follows `replicaCount`, so at
0 the PDB stays present for policy and does not block drain, and
at 1 it blocks voluntary drain of the node that runs the pod.

The pod prefers amd64 and can fall back to the Raspberry Pi nodes,
never `ai-00`. It does not move back by itself. Both images must be
multi-arch, so check the digests before pinning older ones.

Failover after node loss is not automatic. Longhorn
`node-down-pod-deletion-policy` is `do-nothing`, so the old pod
stays Terminating and holds the RWO volume. Confirm the node is
powered off, then add the taint
`node.kubernetes.io/out-of-service=nodeshutdown:NoExecute` to it.
Remove the taint once the node is back.

Kill switch: a PR changing only the top-level `replicaCount: 1`
line to `replicaCount: 0` in `values.yaml`, one file, one line.
Before merging, read the live Application auto-sync, self-heal
and prune settings, never only this README. Auto-sync or
self-heal off is a hard stop. CI green read twice via two
channels, head SHA confirmed, squash merge, then wait up to
15 minutes: Argo Synced at a revision containing the merge
(ancestry checked after fetching master), deployment replicas 0,
no pod with the deployment selector, RWO detach complete (no
VolumeAttachment naming the production PV), PVC UID unchanged
and Bound. Any condition unmet in the bound: stop and report
the exact condition. No kubectl scale, no forced pod delete, no
finalizer removal. Signing out of Bridge also stops mail access,
but is never the kill switch test.

Scale back to 1 is the reverse one-line PR, same checks, plus
the rollback ban checks below before branching and again before
merging. Pod Ready, both containers Ready,
PDB present with `minAvailable: 1`, PVC UID unchanged.

## Rollback

Safe rollback keeps both Applications registered. First the git
scale to 0 above. Then a PR removing only
`templates/route-internal.yaml`,
`templates/security-policy.yaml` and
`templates/authorization-policy.yaml`, `values.yaml` and this
README untouched. This README is never removed or edited by a
rollback or restore PR. Any other file voids the pre-approval.
Before merging, read live auto-sync, self-heal and prune;
auto-sync or self-heal off is a hard stop. Re-read latest
master immediately before merging: `replicaCount` still 0 and
the three templates still present, else close unmerged. Record
the PVC UID, CI green twice, head SHA, merge.

Prune can drift between the live read and the sync, so this
sequence runs prune on or off. Leftover objects hold the
Application OutOfSync, so Synced never gates manual deletion.
Wait, inside 15 minutes from merge, for `status.sync.revision`
and `status.operationState.syncResult.revision` both containing
the merge by ancestry, `status.operationState.phase` Succeeded,
deployment replicas 0 with no pod, both Applications
registered, PVC UID unchanged and Bound, all Application fields
from one read per poll, master fetched before each ancestry
check. Immediately before deleting, re-read latest master: the
three templates still absent and `replicaCount` still 0, else
stop and do not delete. Then delete, if present, by exact kind
and name, in order, verifying each absent before the next:
HTTPRoute `proton-mail-internal`, SecurityPolicy
`proton-mail-authentication`, AuthorizationPolicy
`proton-mail`, AuthorizationPolicy `proton-mail-workload`, each
`kubectl delete <kind> <name> -n
proton-mail`, never by label or wildcard. NotFound with the
object verified absent counts as absent. Any other delete error
stops the sequence there. Then request an Argo refresh with
`kubectl annotate application proton-mail -n argocd
argocd.argoproj.io/refresh=normal --overwrite` and require
Synced at a revision containing the merge with all four absent,
inside the same 15 minute bound. End state: replicas 0, no pod,
both Applications registered, PVC UID unchanged and Bound, no
Service endpoints, route reaches no wrapper. ExternalSecret and
secret stay until the vault decision.

## Scale-up ban after rollback

From the rollback merge, git scale 0 to 1 is banned and its
pre-approval void. The wrapper has no auth of its own and would
run with no route or auth policy. The ban covers every route to
1: gate 3, session-expiry re-login, kill switch test, bad-image
pin-back, Argo sync to an older revision, direct kubectl scale
or deployment edit, and a revert of the rollback merge, which
counts as a restore and needs the same approval below. Already
at 1 while the ban is in force is not a pass: no mail reads,
scale back to 0, hard stop.

The ban lifts only when all of these complete, in order: the
account owner approves restoring exactly the three route and
auth templates verbatim from before the rollback merge, diffed
against that revision, `values.yaml` untouched at
`replicaCount: 0`; that restore merges with CI green twice and
head SHA confirmed; Argo is Synced at a revision containing the
restore merge with the four objects present by exact name at
replicas 0; the one approved scale to 1 for proof runs; the
denial proof rerun passes (Service and pod IP denial, route 401
no token, route 403 wrong subject from a fresh temporary test
client deleted after with cleanup verified, SecurityPolicy
inspection, muse token lists exactly 12 tools, no mail read
before it passes); and the completion record is written in the
goal implementation log naming the rollback merge, restore
merge, Argo Synced revision, proof scale merge, denial rerun
result and date, and temporary client deletion. Templates
present on master alone never lifts the ban. The proof scale
approval is consumed once that scale merge lands; a failed
denial rerun or Argo wait scales back to 0 and any retry needs
fresh approval.

Before any scale to 1 outside the approved proof scale: check
master history for a rollback merge deleting
`templates/route-internal.yaml`, check the completion record
against that history by ancestry, check the live HTTPRoute,
SecurityPolicy and both AuthorizationPolicies present by exact
name with the Application Synced, and check no other open
proton-mail scale, rollback or restore PR exists. Any check
fails: close any scale-to-1 PR unmerged, hard stop.

## First login

First login is done by the account owner alone, by the login-pod
route in the plan, never beside a running main Bridge. Split
address mode must be on before the wrapper first logs in.
