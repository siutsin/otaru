#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

CRD_PATH="$SCRIPT_DIR/../templates"

# Without a token, GitHub limits requests per IP address, which runners share.
RELEASE_JSON=$(curl --retry 3 -sSfL ${GITHUB_TOKEN:+-H "Authorization: Bearer ${GITHUB_TOKEN}"} "https://api.github.com/repos/siutsin/k3s-apiserver-loadbalancer/releases/latest")
LATEST_TAG=$(echo "${RELEASE_JSON}" | jq -r '.tag_name')
PUBLISHED_AT=$(echo "${RELEASE_JSON}" | jq -r '.published_at')
ASSET_DIGEST=$(echo "${RELEASE_JSON}" | jq -r '.assets[] | select(.name == "install.yaml") | .digest // empty')
export LATEST_TAG

if [ -z "${LATEST_TAG}" ] || [ "${LATEST_TAG}" = "null" ]; then
  echo "Error: Failed to get latest release tag" >&2
  exit 1
fi

# Same 3 day wait Renovate applies to routine updates. A compromised release
# gets 3 days to be noticed before it can auto-merge manifests and RBAC.
PUBLISHED_EPOCH=$(jq -rn --arg t "${PUBLISHED_AT}" '$t | fromdate')
if [ "$(( $(date +%s) - PUBLISHED_EPOCH ))" -lt 259200 ]; then
  echo "Release ${LATEST_TAG} is under 3 days old; skipping"
  exit 0
fi

echo "Using latest release: ${LATEST_TAG}"

MANIFEST_URL="https://github.com/siutsin/k3s-apiserver-loadbalancer/releases/download/${LATEST_TAG}/install.yaml"
MANIFEST_FILE=$(mktemp)
trap 'rm -f "${MANIFEST_FILE}"' EXIT
curl --retry 3 -sSfL "${MANIFEST_URL}" -o "${MANIFEST_FILE}"

# Fail closed: no digest in the release, or a mismatch, stops the update.
if [ -z "${ASSET_DIGEST}" ] || [ "sha256:$(sha256sum "${MANIFEST_FILE}" | cut -d' ' -f1)" != "${ASSET_DIGEST}" ]; then
  echo "Error: install.yaml digest does not match the release asset digest" >&2
  exit 1
fi

pushd "${CRD_PATH}" >/dev/null

# Split filenames come from kind/name, so drop docs without both: a stray
# doc otherwise becomes templates/-.yaml and breaks helm lint.
yaml_content=$(yq e 'select(.kind != null and .metadata.name != null)' "${MANIFEST_FILE}")

# Argo CD deletes what leaves the chart, and a deleted CRD takes its objects along.
for crd in customresourcedefinition-*.yaml; do
  [ -e "${crd}" ] || continue
  if ! NAME=$(yq '.metadata.name' "${crd}") yq -e 'select(.kind == "CustomResourceDefinition" and .metadata.name == strenv(NAME))' <<<"${yaml_content}" >/dev/null 2>&1; then
    echo "Error: the release has no ${crd}; remove it by hand" >&2
    exit 1
  fi
done

# Only these templates are ours. The release replaces all others.
find . -name '*.yaml' ! -name authorization-policy.yaml ! -name poddisruptionbudget.yaml -delete
echo "${yaml_content}" | yq --split-exp '.kind + "-" + (.metadata.name | sub("\.", "-")) + ".yaml" | downcase'

popd >/dev/null

DEPLOYMENT_FILE="${CRD_PATH}/deployment-k3s-apiserver-loadbalancer-controller-manager.yaml"
NAMESPACE_FILE="${CRD_PATH}/namespace-k3s-apiserver-loadbalancer-system.yaml"
SERVICE_FILE="${CRD_PATH}/service-k3s-apiserver-loadbalancer-controller-manager-metrics-service.yaml"

if [[ -f "${DEPLOYMENT_FILE}" ]]; then
  yq -i '
    .metadata.labels."app.kubernetes.io/version" = strenv(LATEST_TAG) |
    .spec.template.metadata.labels."app.kubernetes.io/version" = strenv(LATEST_TAG) |
    del(.spec.template.spec.containers[] | select(.name == "manager").resources.limits.cpu) |
    (.spec.template.spec.containers[] | select(.name == "manager").resources.limits.memory) = "128Mi" |
    (.spec.template.spec.containers[] | select(.name == "manager").resources.limits."ephemeral-storage") = "64Mi" |
    (.spec.template.spec.containers[] | select(.name == "manager").resources.requests.cpu) = "10m" |
    (.spec.template.spec.containers[] | select(.name == "manager").resources.requests.memory) = "32Mi" |
    (.spec.template.spec.containers[] | select(.name == "manager").resources.requests."ephemeral-storage") = "64Mi" |
    .spec.template.spec.securityContext.runAsUser = 65532 |
    (.spec.template.spec.containers[] | select(.name == "manager").securityContext.readOnlyRootFilesystem) = true
  ' "${DEPLOYMENT_FILE}"
fi

if [[ -f "${NAMESPACE_FILE}" ]]; then
  yq -i '
    .metadata.annotations."argocd.argoproj.io/sync-options" = "Delete=false,Prune=false" |
    .metadata.labels."app.kubernetes.io/version" = strenv(LATEST_TAG) |
    .metadata.labels."istio.io/dataplane-mode" = "ambient" |
    .metadata.labels."istio.io/use-waypoint" = "waypoint" |
    .metadata.labels."istio.io/use-waypoint-namespace" = "istio-waypoints" |
    .metadata.labels."istio.io/ingress-use-waypoint" = "true"
  ' "${NAMESPACE_FILE}"
fi

if [[ -f "${SERVICE_FILE}" ]]; then
  yq -i '
    .metadata.labels."app.kubernetes.io/version" = strenv(LATEST_TAG)
  ' "${SERVICE_FILE}"
fi

# Pin the manager image by index digest, so a re-pushed tag cannot change
# what runs after this manifest merges.
if [[ -f "${DEPLOYMENT_FILE}" ]]; then
  IMAGE=$(yq -r '.spec.template.spec.containers[] | select(.name == "manager") | .image' "${DEPLOYMENT_FILE}")
  if [[ "${IMAGE}" != *"@sha256:"* ]]; then
    IMAGE_REPO="${IMAGE%:*}"
    IMAGE_TAG="${IMAGE##*:}"
    GHCR_TOKEN=$(curl --retry 3 -sSf "https://ghcr.io/token?service=ghcr.io&scope=repository:${IMAGE_REPO#ghcr.io/}:pull" | jq -r '.token')
    IMAGE_DIGEST=$(curl --retry 3 -sSfI -H "Authorization: Bearer ${GHCR_TOKEN}" \
      -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json" \
      "https://ghcr.io/v2/${IMAGE_REPO#ghcr.io/}/manifests/${IMAGE_TAG}" | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}')
    if [ -z "${IMAGE_DIGEST}" ]; then
      echo "Error: could not resolve digest for ${IMAGE}" >&2
      exit 1
    fi
    IMAGE="${IMAGE}@${IMAGE_DIGEST}" yq -i \
      '(.spec.template.spec.containers[] | select(.name == "manager").image) = strenv(IMAGE)' \
      "${DEPLOYMENT_FILE}"
  fi
fi

echo "Created k3s-apiserver-loadbalancer manifest"
