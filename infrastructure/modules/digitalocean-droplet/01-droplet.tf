# Single-use key, valid for an hour: the droplet uses it once on first boot.
# "never" keeps an expired key from changing user_data and replacing the droplet.
resource "tailscale_tailnet_key" "this" {
  description         = var.name
  reusable            = false
  ephemeral           = false
  preauthorized       = true
  expiry              = 3600
  recreate_if_invalid = "never"
  tags                = var.tailscale_tags
}

resource "digitalocean_droplet" "this" {
  name     = var.name
  region   = var.region
  size     = var.size
  image    = var.image
  ssh_keys = var.ssh_key_fingerprints
  ipv6     = true

  user_data = sensitive(templatefile("${path.module}/cloud-init.yaml.tftpl", {
    auth_key = tailscale_tailnet_key.this.key
    hostname = var.name
  }))
}

# No inbound rules: all inbound traffic is dropped, so the droplet is reachable
# only over Tailscale (its outbound connection and DERP relays need no inbound).
resource "digitalocean_firewall" "this" {
  name        = "${var.name}-tailscale-only"
  droplet_ids = [digitalocean_droplet.this.id]

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}
