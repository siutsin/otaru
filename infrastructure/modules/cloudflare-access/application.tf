resource "cloudflare_zero_trust_access_application" "this" {
  zone_id                   = var.zone_id
  name                      = var.name
  domain                    = var.domain
  type                      = var.type
  session_duration          = var.session_duration
  auto_redirect_to_identity = var.auto_redirect_to_identity
  # Binds the auth cookie to the client, hardening against compromised
  # authorization tokens and CSRF attacks (Cloudflare-recommended).
  enable_binding_cookie = true
  # No cross-origin CORS preflight requirement for this application; keep
  # OPTIONS requests behind Access rather than bypassing auth for them.
  options_preflight_bypass = false

  # Only the cluster bypasses the whole hostname. External sources reach only
  # the paths in local.path_applications.
  policies = [
    {
      id         = cloudflare_zero_trust_access_policy.cluster.id
      precedence = 1
    }
  ]

  # Create the path applications before this one drops the external bypasses,
  # so webhooks and probes keep working during a single apply.
  depends_on = [cloudflare_zero_trust_access_application.path]
}

locals {
  # Access path matching covers subpaths, so "/jung2bot/prod" also covers
  # "/jung2bot/prod/" and the more specific "/jung2bot/prod/ping" application
  # wins for its own path. A path application does not inherit the policies of
  # the hostname-wide application, so each one lists the cluster policy too.
  path_applications = {
    argocd-webhook = {
      path     = "/argocd/api/webhook"
      policies = [cloudflare_zero_trust_access_policy.cluster.id, cloudflare_zero_trust_access_policy.github.id]
    }
    jung2bot-prod = {
      path     = "/jung2bot/prod"
      policies = [cloudflare_zero_trust_access_policy.cluster.id, cloudflare_zero_trust_access_policy.telegram.id]
    }
    jung2bot-dev = {
      path     = "/jung2bot/dev"
      policies = [cloudflare_zero_trust_access_policy.cluster.id, cloudflare_zero_trust_access_policy.telegram.id]
    }
    httpbin-probe = {
      path     = "/httpbin/status/200"
      policies = [cloudflare_zero_trust_access_policy.cluster.id, cloudflare_zero_trust_access_policy.webgazer.id]
    }
    jung2bot-prod-ping = {
      path     = "/jung2bot/prod/ping"
      policies = [cloudflare_zero_trust_access_policy.cluster.id, cloudflare_zero_trust_access_policy.webgazer.id]
    }
    jung2bot-dev-ping = {
      path     = "/jung2bot/dev/ping"
      policies = [cloudflare_zero_trust_access_policy.cluster.id, cloudflare_zero_trust_access_policy.webgazer.id]
    }
  }
}

resource "cloudflare_zero_trust_access_application" "path" {
  for_each = local.path_applications

  zone_id                   = var.zone_id
  name                      = "${var.name}-${each.key}"
  domain                    = "${var.domain}${each.value.path}"
  type                      = var.type
  session_duration          = var.session_duration
  auto_redirect_to_identity = var.auto_redirect_to_identity
  enable_binding_cookie     = true
  options_preflight_bypass  = false

  policies = [
    for index, id in each.value.policies : {
      id         = id
      precedence = index + 1
    }
  ]
}
