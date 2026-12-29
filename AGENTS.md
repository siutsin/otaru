# Agent Instructions

## EditorConfig

Before editing any files, read `.editorconfig` at the repository root and
follow its formatting rules for charset, line endings, indentation, trailing
whitespace, final newlines, and line length.

## Multi-Agent Worktree Policy

Use a dedicated Git worktree only when another agent may be active in the same
repository. If no other agent is working in the repo, use the current checkout.

- When a worktree is needed, create one worktree per agent and per task branch,
  for example:
  `git worktree add -b <branch> /tmp/otaru-<task> origin/master`.
- Never have two agents edit the same worktree directory.
- Never intentionally check out the same branch in multiple worktrees.
- Keep commits, tests, and PR loops scoped to that worktree's branch.
- Avoid destructive shared Git operations while another agent is active,
  including force-pushes, hard resets, broad branch deletion, and aggressive
  cleanup.
- Before touching files in an existing checkout, run `git status --short
  --branch` and `git worktree list` to understand what branch and worktree are
  in use.

### Worktree Cleanup

Clean up worktrees and branches that belong to your completed task before your
final response. If a worktree you created must remain open because the task is
not merged, not pushed, or intentionally paused, say so explicitly. Do not clean
up another agent's worktree unless the user explicitly asks.

1. Inspect current worktrees with `git worktree list`.
2. Verify the target worktree has no uncommitted work with
  `git -C <worktree-path> status --short --branch`.
3. If the work is merged or intentionally discarded, remove the worktree with
  `git worktree remove <worktree-path>`.
4. Prune stale worktree metadata with `git worktree prune`.
5. Delete the local task branch only when it is merged or explicitly abandoned:
  `git branch -d <branch>`.
6. Delete the remote task branch only after the PR is merged or the user
  explicitly asks for discard: `git push origin --delete <branch>`.

Do not remove a worktree, local branch, or remote branch that another agent may
still be using. Always report which of your own worktrees were removed and which
remain open.

## GitHub CLI

When waiting on pull requests or CI, use `gh` watch commands instead of `sleep`
loops or manual polling.

- PR checks: `gh pr checks <number> --watch --fail-fast`
- Workflow run: `gh run watch <run-id> --exit-status`
- One-shot status: `gh pr checks <number>` or `gh pr view <number> --json statusCheckRollup`

For cluster or workload readiness, prefer `kubectl wait`, `kubectl rollout
status`, or `kubectl get <resource> -w` rather than `sleep`.

## Testing Protocol

Always run `make test` after making changes and fix any failures immediately.

This executes:

- YAML syntax validation
- Markdown linting
- Helm chart validation
- Terraform linting
- Terragrunt linting
- EditorConfig compliance
- Zizmor audit

## Error Handling Policy

**CRITICAL**: Always fix the root cause of warnings and errors. Never suppress or hide them.

- Do not use output filtering to hide errors
- Do not disable linting rules to bypass checks
- Do not add suppression comments unless absolutely necessary and documented

### Specific Cases

**Helm Charts**: fix coalesce warnings by providing default values,
create missing values.yaml files, resolve template rendering issues.
Memory sizing (all workloads): baseline = p50 usage over the trailing 30d of
Prometheus data (compare against a 14d window as a sanity check); request = ceil(baseline /
0.9) with a 32Mi floor; spike = max usage over the trailing 30d; limit =
ceil(spike * 1.2). For workloads younger than 30d, use all available data.
Never size below a past-incident guardrail recorded in the
resource block's inline comment.
Do not set CPU limits unless the user explicitly asks for them.
Set explicit ephemeral-storage requests and limits with suitable values for the workload.
Whenever you change a resource request or limit (CPU, memory, or
ephemeral-storage), add an inline comment of at most two lines in the resource
block: the trigger (for example the OOMKill exit code and workload), the old
value, and the new value. Replace the previous comment rather than appending.

**Markdown**: fix linting violations directly, never disable markdownlint rules.

## Comments

Write comments sparingly. Code and config show what; a comment gives only
the reason a reader cannot see.

- Keep to one to three lines. Move longer write-ups to
  `documentation/gotcha.md` and point to them.
- Do not restate the next line, narrate history or PR numbers, or leave
  commented-out config. Git holds history.
- Do not repeat a comment across sibling files. Explain once, at the
  source.
- Keep: non-obvious reasons, incident guardrails with the trigger and
  numbers, security and exception rationale, ordering needs, `shortcut:`
  markers, and any tool-parsed directive.
- No decorative separators or banners. Use short plain British English.
- When editing a block, tighten its comments. Do not add to a bloated one.
- Copying a peer chart pattern, such as an annotation or env var, adds no
  comment. Before committing, read the added comment lines in the diff and
  delete each one that does not give a reason the code cannot show.

## Cluster Access

KEDA SQS scalers use operator IRSA, not workload identity. See
`documentation/gotcha.md`.

Jung2bot event-queue visibility is 60s (HTTP timeout 10s). FIFO save
visibility is 30s (flush 10s). See `documentation/gotcha.md`.

Use the Kubernetes MCP tools for live cluster inspection whenever they are
available. Prefer them for read-only diagnostics such as listing Pods, reading
events, checking Argo CD Applications, inspecting resources, logs, and metrics
before falling back to `kubectl`.

MCP edge auth and local agentgateway layout are documented in
`documentation/mcp-auth.md`. Agents should use the local front door only.

For mutating operations, keep GitOps as the source of truth: patch the repo and
let Argo CD reconcile unless the user explicitly asks for an emergency live
change.

Under Istio ambient, ztunnel re-originates pod egress traffic from the node,
so the cluster NetworkPolicy controller never evaluates egress rules for
mesh-captured workloads. Treat egress NetworkPolicy rules as a statement of
intent, not an enforced control. For waypoint-bound destinations, the
destination waypoint AuthorizationPolicy is the enforced control. Gateway JWT
validation applies only to gateway-routed traffic. Ingress passes the
waypoint: the gateway routes to the Service, and the waypoint checks the
caller, port and path, and for some Services the token. Kyverno refuses a pod
policy that names other callers. See
[Istio Connectivity](documentation/connectivity.md). Live probes from the
browserless pod on 2026-10-17 reached pod, node and LAN addresses despite a
correct egress policy that lists those ranges as excepted. The service-range
probe reached the destination waypoint and was denied with 403.

## Memory sizing recommendations (KRR replacement)

The self-healing loop cannot run KRR: it needs the Kubernetes API and this
runner has no kubeconfig by design. Run
`.claude/skills/right-sizing/bin/sizing-recommendations.py` instead. It
queries Prometheus directly (the same data KRR uses) and applies the memory
sizing rule above. KRR itself still works for ad-hoc runs from the LAN.

## Node Reboot Policy

Some Raspberry Pi nodes use LUKS encrypted root disks and do not return from a
plain reboot until the initramfs unlock step runs.

- Never reboot a node directly with `reboot`, `shutdown`, `systemctl reboot`,
  `kubectl debug`, or Ansible's generic `reboot` module.
- Use the repository's LUKS-aware Ansible playbooks for planned node reboots so
  they can cordon/drain, wait for initramfs dropbear, unlock LUKS, wait for SSH,
  and uncordon safely.
- For rolling maintenance, use `make maintenance` with
  `OTARU_LUKS_PASSWORD` available in the controller environment.
- For workload-only restarts that do not reboot hosts, use `make restart`.
- If a LUKS node is already waiting in initramfs after boot, unlock it with the
  documented make target, for example `make unlock <node-name>`.
- For emergency single-node reboot work, first check whether the target is in
  the `luks_root_nodes` inventory group; if it is, do not proceed unless a
  LUKS-aware playbook or `make unlock <node-name>` workflow is used.

## CloudNativePG Upgrades

The operator chart version is `targetRevision` in `argocd/manifest.jsonnet`.
Renovate opens the PR and a human merges it, because an operator upgrade
restarts every database. A single-instance cluster, such as `hydra`, is down
during its restart.

1. Read the release notes and the "Upgrading to" section for every version in
  between. Check that the Barman Cloud plugin supports the new version.
2. Confirm that both clusters are healthy, Longhorn volumes are healthy, and the
  latest `Backup` of each cluster completed within the last day.
3. Merge outside the hourly repave run at :40. Upgrade the operator alone, never
  with a PostgreSQL image change.
4. Wait until both clusters report `Cluster in healthy state` with all instances
  ready and WAL archiving working: `kubectl cnpg status <cluster> -n <ns>`.
5. Take a new backup of each cluster, then run its `verify-pitr` CronJob once to
  prove that a restore works.

If a cluster does not recover, stop and ask the user. Do not delete a `Cluster`,
PVC or backup. A PostgreSQL major upgrade needs explicit approval.

## Release Age

First-party application changes, such as heartbeats, can go live as soon as they
are released. The three-day release-age delay applies only to routine dependency
updates. Keep the delay in the update scripts and in the Renovate configuration.

## Tool Selection

| File Type   | Tool                  | Purpose                   |
|-------------|-----------------------|---------------------------|
| YAML        | `yq`                  | Parsing and modification  |
| Helm Charts | `helm`                | Validation and templating |
| Terraform   | `tofu` or `terraform` | Infrastructure as code    |
| Terragrunt  | `terragrunt`          | Terraform wrapper         |
| Markdown    | `markdownlint-cli2`   | Linting and validation    |

Before widening a pinned provider version constraint in `infrastructure/version.hcl`,
read `documentation/gotcha.md` for the Cloudflare provider state-migration gotcha —
large version jumps can break `plan`/`import` on resources whose schema changed,
not just produce plan noise.

## New Helm Chart Onboarding Checklist

When adding a new app under `helm-charts/<name>/`, update every integration
point below that applies. Missing one is a common production failure mode
(route `NotAllowedByListeners`, ExternalSecret blocked by Kyverno, pod never
Ready on a wrong probe path). Use a peer chart (for example `httpbin`,
`kubernetes-mcp-server`, or `unifi-mcp`) as the template.

### Chart package (`helm-charts/<name>/`)

- [ ] `Chart.yaml`, `values.yaml`, `.helmignore`, and templates for the workload
- [ ] Image digest-pinned (`tag: <version>@sha256:…`), not a floating tag alone
- [ ] Resources: memory request = memory limit; no CPU limit unless explicitly
  requested; ephemeral-storage request and limit set
- [ ] Pod/container securityContext: non-root, drop `ALL`, read-only rootfs when
  feasible (compensate in the chart if the upstream image runs as root)
- [ ] Probes that match what the process actually exposes (HTTP path that
  returns 2xx/3xx, or `tcpSocket` when there is no health endpoint)
- [ ] `Service` + `ServiceAccount` (`automountServiceAccountToken: false` unless
  the workload needs the API)
- [ ] Ambient mesh: `AuthorizationPolicy` with `targetRefs` on the `Service` and
  `from.source.principals` allowing the gateway SA
  (`cluster.local/ns/gateway/sa/gateway`) for ingress-backed ports, plus a
  `<workload>-workload` policy with a pod `selector`, because traffic to the
  pod IP bypasses the `Service` policy. The pod policy names only the waypoint,
  and Prometheus on a metrics port, not the gateway. Add that port to
  `metricsPorts` in `helm-charts/kyverno-policy/templates/mesh-callers.yaml`.
  Every ALLOW rule names its callers and ports. Kyverno refuses anything else
  (`restrict-pod-policy-callers`, `restrict-service-policy-callers`).
  Do not set `istio.io/dataplane-mode: none` or relax `STRICT` mTLS.
  Exceptions: `mesh-authorization-exception.yaml` and
  `mesh-callers-exception.yaml` in `helm-charts/kyverno-policy/templates/`
- [ ] A backend that closes idle connections earlier than one hour:
  `DestinationRule` whose `idleTimeout` is shorter than the server's own idle
  close
- [ ] HTTPRoute JWT: Envoy Gateway `SecurityPolicy` targeting the route
  (issuer/JWKS + deny-by-default authz). To check the token at the waypoint
  too, add a `RequestAuthentication` with `targetRefs` on the Service, and
  name the required claims in its `AuthorizationPolicy`. ClusterPolicy
  `require-security-policy` enforces this for every new HTTPRoute; do not add
  the route to `requireSecurityPolicy.excludedRoutes` unless deliberately
  grandfathering without JWT
- [ ] Secrets: `ExternalSecret` → ClusterSecretStore `onepassword-secret-store`,
  plus Reloader (`reloader.stakater.com/auto: "true"`) when secret rotation
  should restart pods
- [ ] Ingress: internal and/or public `HTTPRoute` as needed (path rewrites,
  hostnames under `*.internal.siutsin.com` or public names)
- [ ] Objects the Kyverno policies mandate (`Enforce` — admission denies
  the workload without them): a `PodDisruptionBudget` selecting the
  workload by its `app.kubernetes.io/name` label (ClusterPolicy
  `require-pod-disruption-budget`, every `Deployment` and `StatefulSet`),
  plus the `SecurityPolicy` and `AuthorizationPolicy` items above
  (`require-security-policy`,
  `require-authorization-policy-for-ambient-services`,
  `require-workload-authorization-policy`)
- [ ] Fields the Kyverno policies mandate on every container and
  initContainer: cpu, memory and ephemeral-storage requests, and memory
  and ephemeral-storage limits (`require-workload-resources`);
  `allowPrivilegeEscalation: false` and
  drop `ALL` (`require-container-hardening`); an explicit non-`latest`
  image tag (`require-image-tag`)

### GitOps registration

- [ ] `argocd/manifest.jsonnet` — Application entry (`wave`, `name`,
  `namespace`; optional `path` / `helm` overrides). Path defaults to
  `helm-charts/<name>` when omitted
- [ ] `helm-charts/namespaces/values.yaml` — namespace list entry. Ambient labels
  default on. Sync the labelled Namespace before the app. Bare Argo CD
  `CreateNamespace` requests fail unless the name has a PolicyException in
  `mesh-namespace-exception.yaml`. Only those names can use `ambient: false`.

### Kyverno (`helm-charts/kyverno-policy/values.yaml`)

- [ ] **`clusterSecretStorePolicy.allowedNamespaces`** — required for any
  ExternalSecret that reads 1Password via `onepassword-secret-store`. Map
  `namespace: [1Password item name, …]`
- [ ] **`barmanObjectStorePolicy.allowedNamespaces`** — only if the chart uses
  CloudNativePG Barman object stores
- [ ] **Exclude-list policies** (`workloadResourcesPolicy`,
  `requireImageTagPolicy`, `requireContainerHardeningPolicy`,
  `meshAuthorizationPolicy`) — do **not** add the new namespace by default;
  make the chart compliant instead. Only add an exclude when the user
  explicitly accepts the risk and documents why

### Envoy Gateway (`helm-charts/envoy-gateway/templates/gateway.yaml`)

- [ ] HTTPS listener `allowedRoutes.namespaces` selector — add the chart
  namespace or the HTTPRoute stays `NotAllowedByListeners` and the hostname
  404s
- [ ] Extra listeners (TCP/UDP, non-443) only if the chart needs them; add the
  namespace to that listener's allowlist the same way

### Secrets and docs outside the chart

- [ ] 1Password item in the vault used by Connect (typically `github-otaru`),
  field names matching the ExternalSecret `remoteRef` properties. Prefer
  creating the item via `op`; never commit secret values
- [ ] `README.md` Cluster Components (and SaaS table if an external dependency
  is new)
- [ ] `documentation/secrets.md` or other docs only when the secret layout is
  non-obvious or operator-facing

### Verify before merge

- [ ] Render the chart (`helm template`) and diff the rendered object
  kinds against the peer chart used as the template. Account for every
  difference before merge
- [ ] `make test` green (Helm lint/template, YAML, markdown, EditorConfig, …)
- [ ] After merge/sync: Application Synced/Healthy, ExternalSecret Ready (if
  any), pod Ready, HTTPRoute `Accepted`, and a real request through the
  published hostname or in-cluster Service
