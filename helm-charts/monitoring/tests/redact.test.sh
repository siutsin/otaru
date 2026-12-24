#!/usr/bin/env bash
# Runs the Fluent Bit redaction script from values.yaml against fake secrets.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
yq -r '.fluent-bit.luaScripts["redact.lua"]' values.yaml > "$tmp/redact.lua"
cat > "$tmp/test.lua" <<'LUA'
dofile(arg[1])
local S = ("x9"):rep(24)
local masked = {
  jwt = "auth eyJhbGciOi.eyJzdWIiOiJ4." .. S .. " end",
  bearer = "Authorization: Bearer " .. S,
  basic = "authorization: basic " .. S,
  url = "postgres://app:" .. S .. "@db:5432/app",
  query = "GET /v1?user=a&access_token=" .. S .. "&page=2",
  query_first = "url=https://x.test/v1?api_key=" .. S,
  json = '{"password":"' .. S .. '","user":"bob"}',
  escaped = '{\\"clientSecret\\": \\"' .. S .. '\\"}',
  header = "X-Api-Key: " .. S,
  telegram = "https://api.telegram.org/bot12345678:AA" .. S .. "/send",
  github = "ghp_" .. S,
  k3s = "K10" .. ("ab"):rep(32) .. "::server:" .. S,
  pem = "-----BEGIN EC PRIVATE KEY-----\n" .. S,
}
for name, line in pairs(masked) do
  local code, _, r = redact_record("t", 0, { log = line })
  assert(code == 2 and r.log:find("[REDACTED]", 1, true) and not r.log:find(S, 1, true), name .. ": " .. r.log)
end
local _, _, r = redact_record("t", 0, { a = { dbPassword = "short", list = { "Bearer " .. S } }, n = 5 })
assert(r.a.dbPassword == "[REDACTED]" and r.a.list[1] == "Bearer [REDACTED]" and r.n == 5, "nested")
_, _, r = redact_record("t", 0, { log = masked.query })
assert(r.log == "GET /v1?user=a&access_token=[REDACTED]&page=2", "context: " .. r.log)
for _, line in ipairs({
  "Unable to authenticate the request err=\"[invalid bearer token, context canceled]\"",
  "automountServiceAccountToken: false",
  "secret=teslamate-20260412-superuser",
  "GET http://monitoring-loki:3100/ready 200",
  "password: false",
}) do
  local code, _, rec = redact_record("t", 0, { log = line })
  assert(code == 0 and rec.log == line, "changed: " .. rec.log)
end
LUA
luajit "$tmp/test.lua" "$tmp/redact.lua"
echo "redaction tests passed"
