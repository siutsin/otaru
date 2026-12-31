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
# The zot image must keep the :443 host that bypasses its own mirror.
# A rewrite back to dhi.io/zot deadlocks the next digest bump.
zot_repo=$(yq -r '.zot.image.repository' helm-charts/zot/values.yaml)
if [[ "$zot_repo" != "dhi.io:443/zot" ]]; then
  echo "zot: image repository $zot_repo is not dhi.io:443/zot"
  failed=1
fi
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
# Regenerating the chart manifest restores the upstream ghcr.io pins, so
# require the dhi.io repositories here as well as matching tags.
plugin_image=$(yq -r '.spec.template.spec.containers[0].image' helm-charts/cloudnative-pg-plugin-barman-cloud/templates/deployment-barman-cloud.yaml)
sidecar_secret=(helm-charts/cloudnative-pg-plugin-barman-cloud/templates/secret-plugin-barman-cloud-*.yaml)
sidecar_image=""
if [[ ${#sidecar_secret[@]} -eq 1 && -f "${sidecar_secret[0]}" ]]; then
  sidecar_image=$(yq -r '.data.SIDECAR_IMAGE' "${sidecar_secret[0]}" | base64 -d)
else
  echo "cloudnative-pg-plugin-barman-cloud: expected one sidecar Secret template"
  failed=1
fi
case "$plugin_image" in
  dhi.io/cloudnative-pg-plugin-barman-cloud:*@sha256:*) ;;
  *) echo "cloudnative-pg-plugin-barman-cloud: plugin image $plugin_image is not a pinned dhi.io image"; failed=1 ;;
esac
case "$sidecar_image" in
  dhi.io/cloudnative-pg-plugin-barman-cloud-sidecar:*@sha256:*) ;;
  *) echo "cloudnative-pg-plugin-barman-cloud: sidecar image $sidecar_image is not a pinned dhi.io image"; failed=1 ;;
esac
if [[ -n "$sidecar_image" ]]; then
  plugin_tag="${plugin_image%%@*}"
  plugin_tag="${plugin_tag##*:}"
  sidecar_tag="${sidecar_image%%@*}"
  sidecar_tag="${sidecar_tag##*:}"
  if [[ "${plugin_tag#v}" != "${sidecar_tag#v}" ]]; then
    echo "cloudnative-pg-plugin-barman-cloud: plugin tag $plugin_tag differs from sidecar tag $sidecar_tag"
    failed=1
  fi
fi
exit "$failed"
