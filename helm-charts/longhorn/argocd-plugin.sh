#!/bin/sh
# Render like the Argo CD helm source, minus the support-bundle objects.
# The upstream chart hardcodes a cluster-admin binding for its diagnostics
# feature, with no values toggle, and the feature is unused here.
set -eu

: "${LONGHORN_BACKUP_TARGET:?}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work"

helm repo add longhorn https://charts.longhorn.io >/dev/null
helm dependency build . >/dev/null
helm template longhorn . \
  --namespace longhorn-system \
  --set-string "longhorn.defaultBackupStore.backupTarget=${LONGHORN_BACKUP_TARGET}" \
  >"$work/render.yaml"

cat >"$work/kustomization.yaml" <<'EOF'
resources:
  - render.yaml
patches:
  - patch: |-
      apiVersion: v1
      kind: ServiceAccount
      metadata:
        name: longhorn-support-bundle
        namespace: longhorn-system
      $patch: delete
  - patch: |-
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRoleBinding
      metadata:
        name: longhorn-support-bundle
      $patch: delete
  # Helm hooks are not translated for plugin output, so map the two hook
  # Jobs to the Argo CD hook equivalents the helm source would produce.
  # The hook containers set no resources, which require-workload-resources
  # denies; mirror longhorn-manager (same binary, values.yaml).
  - target:
      kind: Job
      name: longhorn-post-upgrade
      namespace: longhorn-system
    patch: |-
      - op: remove
        path: /metadata/annotations/helm.sh~1hook
      - op: remove
        path: /metadata/annotations/helm.sh~1hook-delete-policy
      - op: add
        path: /metadata/annotations/argocd.argoproj.io~1hook
        value: PostSync
      - op: add
        path: /metadata/annotations/argocd.argoproj.io~1hook-delete-policy
        value: HookSucceeded,BeforeHookCreation
      - op: add
        path: /spec/template/spec/containers/0/resources
        value:
          requests:
            cpu: 150m
            memory: 250Mi
            ephemeral-storage: 64Mi
          limits:
            memory: 1536Mi
            ephemeral-storage: 64Mi
  - target:
      kind: Job
      name: longhorn-uninstall
      namespace: longhorn-system
    patch: |-
      - op: remove
        path: /metadata/annotations/helm.sh~1hook
      - op: remove
        path: /metadata/annotations/helm.sh~1hook-delete-policy
      - op: add
        path: /metadata/annotations/argocd.argoproj.io~1hook
        value: PreDelete
      - op: add
        path: /metadata/annotations/argocd.argoproj.io~1hook-delete-policy
        value: BeforeHookCreation,HookSucceeded
      - op: add
        path: /spec/template/spec/containers/0/resources
        value:
          requests:
            cpu: 150m
            memory: 250Mi
            ephemeral-storage: 64Mi
          limits:
            memory: 1536Mi
            ephemeral-storage: 64Mi
EOF

kustomize build "$work" >"$work/out.yaml"
# An untranslated helm hook would become a plain resource, so fail instead.
if grep -q 'helm.sh/hook' "$work/out.yaml"; then
  echo "untranslated helm hook in render" >&2
  exit 1
fi
# Fail if a future chart reintroduces the stripped objects under any name.
if grep -Eq 'cluster-admin|name: longhorn-support-bundle' "$work/out.yaml"; then
  echo "support-bundle cluster-admin object in render" >&2
  exit 1
fi
cat "$work/out.yaml"
