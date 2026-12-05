include {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_parent_terragrunt_dir()}//modules/tailscale"
}

locals {
  tfconfig = jsondecode(file(get_env("OTARU_TF_CONFIG_FILE")))
  tailnet  = local.tfconfig.tailscale
}

inputs = {
  acl                = file("${get_terragrunt_dir()}/policy.hujson")
  nameservers        = ["192.168.10.51"]
  magic_dns          = true
  override_local_dns = true
  devices            = local.tailnet.devices
}
