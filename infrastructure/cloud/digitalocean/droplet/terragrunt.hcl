include {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_parent_terragrunt_dir()}//modules/digitalocean-droplet"
}

locals {
  tfconfig = jsondecode(file(get_env("OTARU_TF_CONFIG_FILE")))
}

inputs = {
  name                 = "devserver-do-lon1"
  ssh_key_fingerprints = local.tfconfig.digitalocean.ssh_key_fingerprints
  tailscale_tags       = ["tag:devserver"]
}
