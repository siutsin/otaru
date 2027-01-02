#!/bin/bash

# Fail when a pinned digest is a single-arch child manifest, not the multi-arch
# index: it works until the pod lands on another architecture ("exec format
# error"). See documentation/gotcha.md ("A Pinned Digest Can Silently Be
# Single-Arch, Not Multi-Arch").

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/common.sh"

CHARTS_DIR="${1:-./helm-charts}"
TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/check-image-digests.XXXXXX")
PINS_FILE="${TEMP_DIR}/pins"
FAILURES_FILE="${TEMP_DIR}/failures"
HEADER_FILE="${TEMP_DIR}/headers"
BODY_FILE="${TEMP_DIR}/body"

cleanup() {
    rm -rf "$TEMP_DIR"
}

trap cleanup EXIT

if ! command_exists yq; then
    exit_with_error "yq is not installed or not in PATH"
fi

if ! command_exists jq; then
    exit_with_error "jq is not installed or not in PATH"
fi

if ! directory_exists "$CHARTS_DIR"; then
    exit_with_error "Charts directory '$CHARTS_DIR' does not exist"
fi

INLINE_IMAGE_RE='image:[[:space:]]*[a-zA-Z0-9][a-zA-Z0-9./_-]*:[a-zA-Z0-9._-]+@sha256:[0-9a-f]{64}'
MANIFEST_ACCEPT="application/vnd.oci.image.index.v1+json,"
MANIFEST_ACCEPT="$MANIFEST_ACCEPT application/vnd.docker.distribution.manifest.list.v2+json,"
MANIFEST_ACCEPT="$MANIFEST_ACCEPT application/vnd.oci.image.manifest.v1+json,"
MANIFEST_ACCEPT="$MANIFEST_ACCEPT application/vnd.docker.distribution.manifest.v2+json"

collect_pins() {
    local file="$1"
    local line repository tag_digest registry

    # Structured `{registry?, repository, tag}` maps, anywhere in the tree.
    # Separator is `|`: `read` collapses leading empty tab fields, which would
    # break the empty-registry case.
    while IFS='|' read -r registry repository tag_digest; do
        if [ -z "$repository" ]; then
            continue
        fi
        if [ -n "$registry" ]; then
            repository="${registry}/${repository}"
        fi
        printf '%s|%s|%s\n' "$repository" "$tag_digest" "$file" >> "$PINS_FILE"
    done < <(
        yq eval-all \
            '[..] | .[] | select(tag == "!!map")
            | select(has("tag") and has("repository"))
            | [(.registry // ""), .repository, .tag] | join("|")' \
            "$file" 2>/dev/null || true
    )

    # Inline single-line form: image: repo:tag@sha256:digest
    while IFS= read -r line; do
        if [ -z "$line" ]; then
            continue
        fi
        line="${line#*image:}"
        line="$(echo "$line" | sed -E 's/^[[:space:]]+//')"
        repository="${line%%:*}"
        tag_digest="${line#*:}"
        printf '%s|%s|%s\n' "$repository" "$tag_digest" "$file" >> "$PINS_FILE"
    done < <(grep -oE "$INLINE_IMAGE_RE" "$file" 2>/dev/null || true)
}

registry_host_and_path() {
    local repository="$1"
    local first rest

    if [[ "$repository" == ghcr.io/* ]]; then
        echo "ghcr.io" "${repository#ghcr.io/}"
        return
    fi
    if [[ "$repository" != */* ]]; then
        echo "registry-1.docker.io" "library/${repository}"
        return
    fi
    first="${repository%%/*}"
    rest="${repository#*/}"
    if [[ "$first" == *.* || "$first" == *:* ]]; then
        if [ "$first" = "docker.io" ]; then
            echo "registry-1.docker.io" "$rest"
        else
            echo "$first" "$rest"
        fi
        return
    fi
    echo "registry-1.docker.io" "$repository"
}

fetch_token() {
    local host="$1" repo_path="$2" scope

    scope="repository:${repo_path}:pull"
    case "$host" in
        ghcr.io)
            curl -fsS "https://ghcr.io/token?service=ghcr.io&scope=${scope}" 2>/dev/null \
                | jq -r '.token // empty' 2>/dev/null || true
            ;;
        registry-1.docker.io)
            curl -fsS "https://auth.docker.io/token?service=registry.docker.io&scope=${scope}" 2>/dev/null \
                | jq -r '.token // empty' 2>/dev/null || true
            ;;
        dhi.io|dhi.io:443)
            [ -n "${DOCKERHUB_TOKEN:-}" ] || return 0
            curl -fsS -u "${DOCKERHUB_USERNAME:-}:${DOCKERHUB_TOKEN}" \
                "https://dhi.io/token?service=registry.docker.io&scope=${scope}" 2>/dev/null \
                | jq -r '.token // empty' 2>/dev/null || true
            ;;
        *)
            echo ""
            ;;
    esac
}

# Prints "OK", "WARN: <message>" or "FAIL: <message>". Never returns non-zero,
# so a registry hiccup is a WARN and cannot abort the check.
check_pin() {
    local repository="$1" tag="$2" digest="$3" source="$4"
    local host repo_path token index_digest media_type arch

    read -r host repo_path <<< "$(registry_host_and_path "$repository" || true)"
    token=$(fetch_token "$host" "$repo_path" || true)

    if ! curl -fsS -D "$HEADER_FILE" \
        -H "Accept: $MANIFEST_ACCEPT" \
        ${token:+-H "Authorization: Bearer $token"} \
        "https://${host}/v2/${repo_path}/manifests/${tag}" -o "$BODY_FILE" 2>/dev/null; then
        echo "WARN: ${repository}:${tag} -- could not verify (registry request failed); skipping"
        return 0
    fi

    index_digest=$( (grep -i '^docker-content-digest:' "$HEADER_FILE" || true) | tr -d '\r' | awk '{print $2}')
    media_type=$(jq -r '.mediaType // ""' "$BODY_FILE" 2>/dev/null || echo "")

    case "$media_type" in
        application/vnd.oci.image.index.v1+json|application/vnd.docker.distribution.manifest.list.v2+json)
            ;;
        *)
            # No multi-arch index for this tag right now; any pin is fine.
            echo "OK"
            return 0
            ;;
    esac

    if [ "$digest" = "$index_digest" ]; then
        echo "OK"
        return 0
    fi

    if jq -e --arg d "$digest" '.manifests[]? | select(.digest == $d)' "$BODY_FILE" >/dev/null 2>&1; then
        arch=$(jq -r --arg d "$digest" '.manifests[] | select(.digest == $d) | .platform.architecture // "unknown"' "$BODY_FILE" 2>/dev/null || echo "unknown")
        echo "FAIL: ${source}: ${repository}:${tag}@${digest} is pinned to the ${arch}-only child manifest, not the multi-arch index. Re-pin to @${index_digest}."
        return 0
    fi

    # Neither index nor child: the tag moved past this pin, which is fine.
    echo "OK"
}

: > "$PINS_FILE"
while IFS= read -r -d '' file; do
    collect_pins "$file"
done < <(find "$CHARTS_DIR" -name '*.yaml' -print0)

if [ "$#" -eq 0 ]; then
    jsonnet -S -e '
      local image = (import "argocd/lib/helm-overrides.libsonnet").cnpg.valuesObject.image;
      std.join("|", [image.repository, image.tag, "argocd/lib/helm-overrides.libsonnet"])
    ' >> "$PINS_FILE" || exit_with_error "Cannot read the CloudNativePG operator pin"
    # The Barman sidecar pin is base64 in a Secret, so the YAML scan misses it.
    sidecar_secret=("$CHARTS_DIR"/cloudnative-pg-plugin-barman-cloud/templates/secret-plugin-barman-cloud-*.yaml)
    if [ "${#sidecar_secret[@]}" -ne 1 ] || [ ! -f "${sidecar_secret[0]}" ]; then
        exit_with_error "Cannot read the Barman sidecar pin"
    fi
    sidecar_image=$(yq -r '.data.SIDECAR_IMAGE' "${sidecar_secret[0]}" | base64 -d) \
        || exit_with_error "Cannot read the Barman sidecar pin"
    printf '%s|%s|%s\n' "${sidecar_image%%:*}" "${sidecar_image#*:}" \
        "${sidecar_secret[0]}" >> "$PINS_FILE"
fi

sort -u -t '|' -k1,1 -k2,2 "$PINS_FILE" -o "$PINS_FILE"

checked=0
: > "$FAILURES_FILE"
while IFS='|' read -r repository tag_digest source; do
    if [ -z "$repository" ]; then
        continue
    fi
    checked=$((checked + 1))
    # Require digest pins for KEDA; other charts still have unpinned tags.
    case "$source" in
        */keda/values.yaml)
            if [[ ! "$tag_digest" =~ ^.+@sha256:[0-9a-f]{64}$ ]]; then
                echo "FAIL: ${source}: ${repository}:${tag_digest} is missing a @sha256 digest pin." >> "$FAILURES_FILE"
                continue
            fi
            ;;
    esac
    tag="${tag_digest%%@*}"
    digest="${tag_digest#*@}"
    result=$(check_pin "$repository" "$tag" "$digest" "$source" || true)
    case "$result" in
        FAIL:*)
            echo "$result" >> "$FAILURES_FILE"
            ;;
        WARN:*)
            echo "$result"
            ;;
    esac
done < "$PINS_FILE"

log_info "Checked $checked pinned image digest(s)."

if [ -s "$FAILURES_FILE" ]; then
    echo ""
    log_error "$(wc -l < "$FAILURES_FILE" | tr -d ' ') mispinned digest(s) found:"
    echo ""
    while IFS= read -r line; do
        echo "  - ${line#FAIL: }"
    done < "$FAILURES_FILE"
    exit 1
fi

log_success "All pinned digests are correct: index-pinned or genuinely single-arch."
