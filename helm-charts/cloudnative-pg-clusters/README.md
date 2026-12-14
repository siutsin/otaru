# cloudnative-pg-clusters

Configures and manages multiple CloudNativePG clusters with ObjectStore resource for PostgreSQL backups to Backblaze B2 using the plugin-barman-cloud.

## Prerequisites

- CloudNativePG operator installed in the cluster
- `cloudnative-pg-plugin-barman-cloud` chart deployed
- 1Password Connect configured with External Secrets Operator
- Backblaze B2 credentials stored in 1Password

## Configuration

### Default Values

```yaml
defaults:
  cluster:
    instances: 1
    storage:
      size: "5Gi"
      storageClass: "longhorn-crypto-global"
    plugins:
    - enabled: true
      name: "barman-cloud.cloudnative-pg.io"
      isWALArchiver: false
      parameters:
        barmanObjectName: "b2-backup"
    backup:
      retentionPolicy: "30d"
  scheduledBackup:
    enabled: true
    schedule: "0 0 */3 * * *"  # Every 3 hours
```

### Cluster Configuration

Define your clusters in `values.yaml` under the `clusters` object:

```yaml
clusters:
  example-db:
    bootstrap:
      initdb:
        database: "example"
        owner: "example"
        secret:
          name: "example-app"

  production-db:
    instances: 3
    storage:
      size: "10Gi"
    backup:
      retentionPolicy: "1d"
    bootstrap:
      initdb:
        database: "production"
        owner: "app"
        secret:
          name: "production-app"

  restored-db:
    bootstrap:
      recovery:
        source: "production-db"
        backup:
          name: "production-db-backup-2024-01-15"
```

## Installation

```bash
helm install cloudnative-pg-clusters ./helm-charts/cloudnative-pg-clusters/
```

## Backups and Retention

Each cluster archives WAL and 3-hourly base backups to the B2 bucket under
`cnpg-backups/<serverName>/`. The ObjectStore compresses both with zstd and
keeps 30 days (`retentionPolicy`). WAL archived before zstd was enabled stays
uncompressed until retention removes it. Restore reads both.

| Prefix                                 | Written by                         | Removed by                                                   |
|----------------------------------------|------------------------------------|--------------------------------------------------------------|
| `cnpg-backups/<serverName>/`           | barman-cloud plugin                | Barman retention, 30 days, only for the current `serverName` |
| `cnpg-backups/<app>-verify-pitr-<id>/` | restore clusters before 2026-12-14 | verify-pitr cleanup and the B2 lifecycle rule                |
| `cnpg-floor/<serverName>-<backupID>/`  | verify-pitr floor pin              | verify-pitr, keeps `backup.floor.keepLast` sets              |
| `pg_dump/teslamate/`                   | `teslamate-backup`                 | `teslamate-verify-pg-dump`, keeps `backup.verify.keepLast`   |

The bucket keeps versions. `aws s3 rm` hides an object, and the bucket
lifecycle rule deletes hidden versions after 1 day. A second rule hides
objects under the `verify-pitr` prefixes after 7 days.

### Orphan Report

The `cnpg-backup-orphan-report` CronJob runs monthly in the `teslamate`
namespace. It lists every top-level prefix under `cnpg-backups/`,
`cnpg-floor/` and `pg_dump/`. It reports a prefix when no live Cluster or
ObjectStore references it and it has had no writes for 30 days. It deletes
nothing. When it finds orphans the Job fails and `CnpgBackupOrphanPrefixes`
fires until a later run succeeds. A failed pod is removed within minutes, so read the report in Loki.

### After a Major Upgrade or New serverName

Barman retention prunes only the `serverName` that a cluster writes to now.
The old prefix stays until you remove it.

1. Wait for base backups, a passing verify-pitr run and 30 days on the new `serverName`. After step 3 you cannot restore to a time before it.
2. Check that no live Cluster references the old name, including `externalClusters` recovery sources: `kubectl get clusters.postgresql.cnpg.io -A -o yaml | grep serverName`.
3. Remove `cnpg-backups/<old serverName>/` and each
  `cnpg-floor/<old serverName>-<YYYYMMDDTHHMMSS>/` set with
  `aws s3 rm --recursive`. Keep the trailing slash: `aws s3 rm` treats the
  path as a plain prefix, and a missing slash or a `-*` pattern also matches
  the live `-pg18` names. This is a database operator action: get approval
  first.

## Generated Resources

For each cluster, the chart generates:

- PostgreSQL Cluster
- Scheduled Backup (if enabled)
- External Secret for B2 credentials
- ObjectStore for B2 backup configuration
