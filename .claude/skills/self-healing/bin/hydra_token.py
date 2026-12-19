"""Hydra access token for gateway routes, reusing the mcp-cli identity.

Tailnet clients present a connector pod IP at the gateway, so CIDR
allowlists deny them. Machine clients pass with a bearer token instead:
client_credentials plus private_key_jwt, same config and token cache as
mcp-cli. Never print the key, assertion or token.
"""

import base64
import json
import os
import secrets
import subprocess
import time
import urllib.parse
import urllib.request

CONFIG_PATH = os.path.expanduser("~/.config/mcp-cli/config.json")
CACHE_DIR = os.path.expanduser("~/.cache/mcp-cli")
TUNNEL_PORT = "3130"


def tunnel_proxy():
    """Tunnel proxy for tailnet-only hosts, derived from HTTPS_PROXY."""
    https_proxy = os.environ.get("HTTPS_PROXY") or os.environ.get("https_proxy")
    if not https_proxy or ":" not in https_proxy:
        return None
    return https_proxy.rsplit(":", 1)[0] + ":" + TUNNEL_PORT


def _b64u(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def _der_to_raw(der):
    """DER ECDSA signature to raw 64-byte R||S."""
    i = 2
    if der[1] & 0x80:
        i = 2 + (der[1] & 0x7F)
    out = b""
    for _ in range(2):
        i += 1
        ln = der[i]
        i += 1
        if ln & 0x80:
            n = ln & 0x7F
            ln = int.from_bytes(der[i : i + n], "big")
            i += n
        val = der[i : i + ln].lstrip(b"\x00").rjust(32, b"\x00")
        out += val[-32:]
        i += ln
    return out


def _assertion(cfg):
    header = {"alg": "ES256", "kid": cfg["kid"], "typ": "JWT"}
    now = int(time.time())
    payload = {
        "iss": cfg["client_id"],
        "sub": cfg["client_id"],
        "aud": cfg["token_endpoint"],
        "jti": secrets.token_hex(16),
        "iat": now,
        "exp": now + 300,
    }
    signing_input = (
        _b64u(json.dumps(header, separators=(",", ":")).encode())
        + "."
        + _b64u(json.dumps(payload, separators=(",", ":")).encode())
    )
    proc = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", cfg["private_key"]],
        input=signing_input.encode(),
        capture_output=True,
    )
    if proc.returncode != 0:
        raise RuntimeError("openssl sign failed")
    return signing_input + "." + _b64u(_der_to_raw(proc.stdout))


def access_token():
    """Valid bearer token, or None when no mcp-cli identity is set up.

    None lets LAN runs proceed on the CIDR rule. A set-up identity that
    fails to mint raises, so tailnet runs fail loud instead of as 403s.
    """
    try:
        with open(CONFIG_PATH) as f:
            cfg = json.load(f)
    except OSError:
        return None
    cache = os.path.join(CACHE_DIR, f"token-{cfg['client_id']}.json")
    try:
        with open(cache) as f:
            cached = json.load(f)
        if cached.get("expires_at", 0) > time.time() + 60:
            return cached["access_token"]
    except (OSError, ValueError, KeyError):
        pass
    data = urllib.parse.urlencode(
        {
            "grant_type": "client_credentials",
            "client_assertion_type": (
                "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"
            ),
            "client_assertion": _assertion(cfg),
            "scope": cfg.get("scopes", ""),
        }
    ).encode()
    req = urllib.request.Request(cfg["token_endpoint"], data=data, method="POST")
    req.add_header("Content-Type", "application/x-www-form-urlencoded")
    req.add_header("Accept", "application/json")
    proxy = tunnel_proxy()
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({"https": proxy} if proxy else {})
    )
    with opener.open(req, timeout=30) as resp:
        tok = json.loads(resp.read().decode())
    tok["expires_at"] = time.time() + tok.get("expires_in", 3600)
    os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)
    # Create owner-only from the start: the file holds a live token.
    fd = os.open(cache, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(tok, f)
    return tok["access_token"]


def token_for(url):
    """Token for gateway routes only; local or LAN-direct URLs need none."""
    host = urllib.parse.urlparse(url).hostname or ""
    if not host.endswith(".internal.siutsin.com"):
        return None
    return access_token()
