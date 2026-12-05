# The single-use key is spent after first boot, so it is replaced with the droplet.
# Add any new argument that forces a new droplet to this list. Editing it rebuilds.
# Manual rebuild: -replace=terraform_data.rebuild
resource "terraform_data" "rebuild" {
  triggers_replace = [
    var.name,
    var.region,
    var.image,
    join(",", sort(var.ssh_key_fingerprints)),
    filesha256("${path.module}/cloud-init.yaml.tftpl"),
  ]
}

# "never": an expired key must not change user_data and replace the droplet.
resource "tailscale_tailnet_key" "this" {
  description         = var.name
  reusable            = false
  ephemeral           = false
  preauthorized       = true
  expiry              = 3600
  recreate_if_invalid = "never"
  tags                = var.tailscale_tags

  lifecycle {
    replace_triggered_by = [terraform_data.rebuild]
  }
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

# On destroy, delete the droplet's Tailscale machine so its name is reusable.
# Needs the Devices Core write scope. A failure does not block the rebuild.
resource "terraform_data" "tailnet_cleanup" {
  triggers_replace = [digitalocean_droplet.this.id]

  input = {
    hostname = var.name
    tags     = join(",", var.tailscale_tags)
  }

  provisioner "local-exec" {
    when       = destroy
    on_failure = continue
    command    = "bash ${path.module}/delete-tailnet-device.sh"

    environment = {
      TS_HOSTNAME = self.input.hostname
      TS_TAGS     = self.input.tags
    }
  }
}

# No inbound rules: reachable only over Tailscale, which connects outbound.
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
