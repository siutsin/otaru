#!/usr/bin/env bash
# A pinned dhi.io tag overrides the chart's appVersion, so a chart bump alone
# would run the old image. Run after the Helm dependencies are built.
set -euo pipefail

# <chart directory>:<dependency>. Add a line only if the image follows appVersion.
charts=(
  cert-manager:cert-manager
  external-secrets:external-secrets
  hydra:hydra
  kyverno:kyverno
  metallb:metallb
  reloader:reloader
  tailscale-operator:tailscale-operator
  trivy-operator:trivy-operator
  vpa:vertical-pod-autoscaler
  zot:zot
)

failed=0
for entry in "${charts[@]}"; do
  dir="helm-charts/${entry%%:*}" dep="${entry#*:}"
  version=$(dep="$dep" yq --yaml-fix-merge-anchor-to-spec=true '.dependencies[] | select(.name == strenv(dep)) | .version' "$dir/Chart.lock")
  # Some repositories add a suffix to the archive name.
  archive=("$dir/charts/$dep-$version"*.tgz)
  app=$(helm show chart "${archive[0]}" | yq --yaml-fix-merge-anchor-to-spec=true '.appVersion')
  tags=$(dep="$dep" yq --yaml-fix-merge-anchor-to-spec=true '.[strenv(dep)] | ..
    | select(tag == "!!map") | select(has("tag"))
    | select((.registry // "") + (.repository // "") | test("^dhi\.io"))
    | .tag' "$dir/values.yaml")
  if [[ -z "$tags" ]]; then
    echo "$dir: no pinned dhi.io image found"
    failed=1
  fi
  for tag in $tags; do
    tag="${tag%%@*}"
    if [[ "${tag#v}" != "${app#v}" ]]; then
      echo "$dir: image tag $tag differs from $dep $version appVersion $app"
      failed=1
    fi
  done
done
# Argo CD installs this chart directly, so there is no local archive.
source_json=$(jsonnet -e '[a.spec.source for a in import "argocd/manifest.jsonnet" if a.metadata.name == "cloudnative-pg"][0]')
repo=$(jq -er '.repoURL' <<< "$source_json")
version=$(jq -er '.targetRevision' <<< "$source_json")
tag=$(jq -er '.helm.valuesObject.image.tag' <<< "$source_json")
app=$(helm show chart cloudnative-pg --repo "$repo" --version "$version" | yq -e '.appVersion')
if [[ "${tag%%@*}" != "${app#v}" ]]; then
  echo "cloudnative-pg: image tag ${tag%%@*} differs from chart $version appVersion $app"
  failed=1
fi
# The Barman plugin and its sidecar are released together. The sidecar pin is
# base64 in a Secret, so Renovate can move the plugin image on its own.
plugin_image=$(yq -r '.spec.template.spec.containers[0].image' helm-charts/cloudnative-pg-plugin-barman-cloud/templates/deployment-barman-cloud.yaml)
sidecar_image=$(yq -r '.data.SIDECAR_IMAGE' helm-charts/cloudnative-pg-plugin-barman-cloud/templates/secret-plugin-barman-cloud-gt85cmh99d.yaml | base64 -d)
plugin_tag="${plugin_image%%@*}"
plugin_tag="${plugin_tag##*:}"
sidecar_tag="${sidecar_image%%@*}"
sidecar_tag="${sidecar_tag##*:}"
if [[ "$plugin_tag" != "$sidecar_tag" ]]; then
  echo "cloudnative-pg-plugin-barman-cloud: plugin tag $plugin_tag differs from sidecar tag $sidecar_tag"
  failed=1
fi
exit "$failed"
