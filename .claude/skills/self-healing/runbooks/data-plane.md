# Data Plane

Database and storage backups. Today that is CloudNativePG (CNPG) for
Postgres and Longhorn for block storage — update the commands below if
either is ever replaced. Read-only for the database operator here — no
mutations (see `references/escalation.md`).

## Checks

- `kubectl get cluster -A` then `kubectl cnpg status <name> -n <ns>` per
  cluster.
- `kubectl get scheduledbackup,backup -A` — any failed or missing recent
  CNPG backups?
- `kubectl -n longhorn-system get recurringjobs.longhorn.io` — jobs
  present? Any failed backup Jobs or pods in `longhorn-system`?
- `kubectl get externalsecrets -A` — any not `Ready`?

MCP note (2026-09-28): when reading ExternalSecrets via the MCP
`resources_list`/`resources_get` tools, set `apiVersion` to
`external-secrets.io/v1` — `v1beta1` no longer resolves
("no matches for kind") and breaks the data-plane checks.

MCP note (2026-10-02): `Backup` lists exceed the MCP ~200 KB output
cap even per namespace (hundreds of backup objects) and truncate into
invalid JSON — do not batch them with other calls. Check the
`ScheduledBackup` CR's `status` (`lastScheduleTime`,
`nextScheduleTime`) plus failure events (`events_list` in the db
namespaces) instead.

## Triage

- CNPG healthy → continue.
- **Accepted noise:** operator `Backup... not found` after a
  successful prune is the upstream bug cloudnative-pg#10851. Re-open if
  backups fail.
- **Real retention failure:** a `RetentionPolicyFailed` Warning event
  on a Cluster is an instance-manager failure. Judge each on its own,
  not as #10851.
- Replica lag or instance down → journal and
  **escalate** (no CNPG mutations) — unless the user explicitly approves
  a live fix (see `references/escalation.md`'s interim-fix exception).
- Failed backups (CNPG scheduled backups, Longhorn recurring jobs): one
  failure with healthy neighbouring backups is a watch (`result: open`).
  Consecutive failures for the same backup, or failures across several
  backups at once, **escalate**.
- **Instance `CrashLoopBackOff` on a faulted/unrecoverable PVC:** first
  check `kubectl get cluster.postgresql.cnpg.io <name> -n <ns> -o
  jsonpath='{.status.currentPrimary} {.status.instancesStatus}'` — if the
  cluster already failed over to a healthy primary and
  `ContinuousArchiving`/`LastBackupSucceeded` conditions are `True`, the
  database service itself is not down, only that one instance. With user
  approval, `kubectl cnpg destroy <cluster> <instance-number> -n <ns>`
  removes the broken instance's pod and PVC together and lets the
  operator recreate it fresh, streaming from the healthy primary — this
  is the CNPG-native recovery path, not a manual PVC/pod delete. The
  operator may recreate it under a new, higher instance number rather
  than reusing the destroyed one.
- **Barman / WAL archiving `exit status 4`:** often disk full on the
  instance PVC. Recovery paths that delete DB PVCs or pods are
  **escalate** only — never unattended. See `documentation/gotcha.md`.
- ExternalSecret not `Ready`: only `force-sync` under the live-action
  rules in `runbooks/merge-policy.md` (concrete upstream-change proof
  required). Otherwise GitOps-fix or escalate if source keys or
  `values.yaml` secret payloads need edits.

- **`CnpgBackupOrphanPrefixes`:** the monthly orphan report found
  unreferenced bucket prefixes. Report the list from Loki (the failed pod is cleaned within minutes) and
  **escalate**. Never delete bucket data unattended. Cleanup steps are in
  `helm-charts/cloudnative-pg-clusters/README.md` ("Backups and
  Retention").

PVC **resize** or delete on database volumes is always escalate (see
`references/escalation.md`), even when space pressure is obvious.
