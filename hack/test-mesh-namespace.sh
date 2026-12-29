#!/bin/bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
helm template kyverno-policy helm-charts/kyverno-policy -s templates/mesh-namespace.yaml > "$tmp/policy.yaml"
helm template kyverno-policy helm-charts/kyverno-policy -s templates/mesh-namespace-exception.yaml > "$tmp/exception.yaml"

# The CLI evaluates the supplied object as a create. Check operation and subresource coverage directly.
yq -e '
  .spec.autogen.validatingAdmissionPolicy.enabled and
  (.spec.matchConstraints.resourceRules | length == 1) and
  (.spec.matchConstraints.resourceRules[0].operations | join(",") == "CREATE,UPDATE") and
  (.spec.matchConstraints.resourceRules[0].resources | join(",") == "namespaces")
' "$tmp/policy.yaml"

apply() {
  "${KYVERNO:-kyverno}" apply "$tmp/policy.yaml" -e "$tmp/exception.yaml" -r "$1"
}

helm template namespaces helm-charts/namespaces > "$tmp/chart.yaml"
apply "$tmp/chart.yaml"

for name in envoy-gateway-system istio-system istio-waypoints keda kube-node-lease kube-public kube-system longhorn-system tailscale; do
  printf '%s\n' --- 'apiVersion: v1' 'kind: Namespace' "metadata: {name: $name}"
done > "$tmp/exempt.yaml"
apply "$tmp/exempt.yaml" | tee "$tmp/result"
grep -q 'skip: 9' "$tmp/result"

helm template namespaces helm-charts/namespaces --set 'namespaces[0].name=default,namespaces[0].ambient=false' > "$tmp/missing.yaml"
yq '.metadata.labels."istio.io/dataplane-mode" = "none"' "$tmp/missing.yaml" > "$tmp/none.yaml"
yq 'select(.metadata.name == "default") | del(.metadata.labels."istio.io/dataplane-mode")' "$tmp/chart.yaml" > "$tmp/removed.yaml"
for name in missing none removed; do
  if apply "$tmp/$name.yaml" | tee "$tmp/result"; then
    echo "Expected refusal for $name" >&2
    exit 1
  fi
  grep -q 'validation Namespaces must keep istio.io/dataplane-mode=ambient' "$tmp/result"
done

yq '.metadata.deletionTimestamp = "2026-12-29T00:00:00Z"' "$tmp/removed.yaml" > "$tmp/finalising.yaml"
apply "$tmp/finalising.yaml" | tee "$tmp/result"
grep -q 'skip: 1' "$tmp/result"
