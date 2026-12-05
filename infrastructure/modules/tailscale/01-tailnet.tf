resource "tailscale_acl" "this" {
  acl = var.acl
}

resource "tailscale_dns_configuration" "this" {
  magic_dns          = var.magic_dns
  override_local_dns = var.override_local_dns

  dynamic "nameservers" {
    for_each = var.nameservers
    content {
      address = nameservers.value
    }
  }
}
