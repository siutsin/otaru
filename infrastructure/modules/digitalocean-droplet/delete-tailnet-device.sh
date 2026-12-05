#!/usr/bin/env bash
# Delete the Tailscale machine of a destroyed droplet so its name is reusable.
# Env: TS_HOSTNAME, TS_TAGS (comma separated), TAILSCALE_OAUTH_CLIENT_ID,
# TAILSCALE_OAUTH_CLIENT_SECRET. DRY_RUN=1 lists matches only.
set -euo pipefail

api="https://api.tailscale.com/api/v2"

# Secrets go through stdin and a header file, never the command line.
token=$(printf 'client_id=%s&client_secret=%s&grant_type=client_credentials' \
  "${TAILSCALE_OAUTH_CLIENT_ID}" "${TAILSCALE_OAUTH_CLIENT_SECRET}" |
  curl -fsS --data-binary @- "${api}/oauth/token" | jq -er '.access_token')

auth_curl() { curl -fsS -H @<(printf 'Authorization: Bearer %s\n' "${token}") "$@"; }

# Hostname and the exact tag set must match, so other machines are never touched.
ids=$(auth_curl "${api}/tailnet/-/devices" |
  jq -r --arg host "${TS_HOSTNAME}" --arg tags "${TS_TAGS}" '
    ($tags | split(",") | sort) as $want
    | .devices[]
    | select(.hostname == $host and ((.tags // []) | sort) == $want)
    | .nodeId')

if [ -z "${ids}" ]; then
  echo "No Tailscale machine named ${TS_HOSTNAME} with a matching tag. Nothing to delete."
  exit 0
fi

for id in ${ids}; do
  if [ "${DRY_RUN:-0}" = "1" ]; then
    echo "Would delete Tailscale machine ${id}"
    continue
  fi
  auth_curl -X DELETE "${api}/device/${id}" >/dev/null
  echo "Deleted Tailscale machine ${id}"
done
