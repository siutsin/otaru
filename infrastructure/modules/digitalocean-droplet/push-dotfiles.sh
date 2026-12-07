#!/usr/bin/env bash
# Apply a dotfiles repo on a new droplet with chezmoi.
# Env: TS_HOSTNAME, DIGITALOCEAN_DOTFILES_REPO (owner/name),
# DIGITALOCEAN_GITHUB_TOKEN.
# The token goes over Tailscale SSH stdin and is never written to disk. It is
# set only for the clone, so scripts run by `chezmoi apply` do not inherit it.
# shellcheck disable=SC2016 # the remote command expands on the droplet
set -euo pipefail

: "${DIGITALOCEAN_GITHUB_TOKEN:?set DIGITALOCEAN_GITHUB_TOKEN to apply dotfiles}"
: "${DIGITALOCEAN_DOTFILES_REPO:?set DIGITALOCEAN_DOTFILES_REPO to apply dotfiles}"
host="dev@${TS_HOSTNAME}"

# Wait up to 20 minutes for the node. The first call may print a Tailscale SSH
# check URL to approve.
for _ in $(seq 120); do
  tailscale ssh "${host}" true >/dev/null && break
  sleep 10
done
tailscale ssh "${host}" true >/dev/null

# Exit 2 means cloud-init finished with warnings.
rc=0
tailscale ssh "${host}" 'cloud-init status --wait' || rc=$?
[ "${rc}" -le 2 ] && [ "${rc}" -ne 1 ] || { echo "cloud-init failed (exit ${rc})" >&2; exit 1; }

# The header applies to the clone only, so .git/config stays token free.
remote='read -r T; A=$(printf "x-access-token:%s" "$T" | base64 -w0); '
remote+='GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.https://github.com/.extraheader '
remote+='GIT_CONFIG_VALUE_0="Authorization: Basic $A" '
remote+="chezmoi init ${DIGITALOCEAN_DOTFILES_REPO}"
printf '%s\n' "${DIGITALOCEAN_GITHUB_TOKEN}" | tailscale ssh "${host}" "${remote}"

tailscale ssh "${host}" 'chezmoi apply'
