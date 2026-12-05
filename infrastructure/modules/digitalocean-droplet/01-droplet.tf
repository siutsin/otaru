resource "digitalocean_droplet" "this" {
  name     = var.name
  region   = var.region
  size     = var.size
  image    = var.image
  ssh_keys = var.ssh_key_fingerprints
  ipv6     = true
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
