# Tags and routes are only managed for devices that have any. An untagged
# device is owned by a user, and an empty set would assert nothing useful.
locals {
  tagged  = { for k, d in var.devices : k => d if length(d.tags) > 0 }
  routing = { for k, d in var.devices : k => d if length(d.routes) > 0 }
}

resource "tailscale_device_tags" "this" {
  for_each = toset(keys(local.tagged))

  device_id = local.tagged[each.key].id
  tags      = local.tagged[each.key].tags
}

resource "tailscale_device_subnet_routes" "this" {
  for_each = toset(keys(local.routing))

  device_id = local.routing[each.key].id
  routes    = local.routing[each.key].routes
}

resource "tailscale_device_key" "this" {
  for_each = toset(keys(var.devices))

  device_id           = var.devices[each.key].id
  key_expiry_disabled = var.devices[each.key].key_expiry_disabled
}

resource "tailscale_device_authorization" "this" {
  for_each = toset(keys(var.devices))

  device_id  = var.devices[each.key].id
  authorized = var.devices[each.key].authorized
}
