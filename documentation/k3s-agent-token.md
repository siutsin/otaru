# K3s agent token migration and rotation

K3s uses the server token to enrol servers and to protect data needed for recovery. Keep that token on the servers.
Workers use a distinct agent token. Without explicit configuration, K3s links `/var/lib/rancher/k3s/server/agent-token`
to the server token, and the worker playbook rejects it.

## Migrate workers

1. Back up etcd and securely retain the matching server token. Use the [K3s backup
  procedure](https://docs.k3s.io/datastore/backup-restore) and keep each snapshot paired with its token.
2. Provision the same distinct agent secret on every server. Use the K3s `agent-token-file` configuration key to point
  to a root-only file, outside Git and separate from the generated `server/agent-token` file. Keep that configuration
  for future server installs and restarts. See the [K3s server
  options](https://docs.k3s.io/cli/server#critical-configuration-values).
3. Restart servers one at a time during approved maintenance. After each restart, make sure that the API and etcd are
  healthy before proceeding. Before touching workers, make sure that every server accepts the new agent token and that
  its generated agent-token file is separate from the server token. Keep secret values out of terminal output and logs.
4. Run the node playbook with a limit of one worker at a time. It reads the generated secure token from the first server
  and passes it as `K3S_TOKEN` to the agent. After each restart, make sure that the agent authenticates with the new
  configuration, its node is Ready and its workloads recover. Confirm enrolment with a fresh or replacement worker
  before rotating the server token.

## Rotate the server token

1. Take a fresh snapshot and retain its matching server token securely. Use the [K3s server token rotation
  procedure](https://docs.k3s.io/cli/token#k3s-token-rotate) on a server. Capture the replacement token securely and
  avoid command arguments or logs that expose the value.
2. Update the server enrolment configuration with the replacement token. Restart each server in turn and make sure that
  the API and etcd recover before proceeding. Any agent still configured with the old server token must move off it.
  Make sure that migrated workers still authenticate with their distinct agent token.
3. Confirm with an approved server enrolment that the replacement server token can join a server. Take a new snapshot and retain the replacement token with it.

If a worker fails to enrol, stop the rollout and fix its agent token configuration before proceeding. If server rotation
requires a restore, follow the [K3s etcd restore procedure](https://docs.k3s.io/cli/etcd-snapshot#restoring-snapshots).
Use the server token that matches the chosen snapshot. Keep earlier server tokens restricted to recovery.
