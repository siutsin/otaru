variable "name" {
  description = "Droplet name"
  type        = string
}

variable "server_hostname" {
  description = "Tailnet name of the Rex server node."
  type        = string
  default     = "rex"
}

variable "region" {
  description = "DigitalOcean region slug"
  type        = string
}

variable "size" {
  description = "Droplet size slug"
  type        = string
  default     = "s-1vcpu-1gb"
}

variable "image" {
  description = "Droplet image slug"
  type        = string
  default     = "ubuntu-26-04-x64"
}

variable "ssh_key_fingerprints" {
  description = "Fingerprints or IDs of SSH keys already in the DigitalOcean account"
  type        = list(string)

  validation {
    condition     = length(var.ssh_key_fingerprints) > 0
    error_message = "At least one SSH key is required, otherwise DigitalOcean emails a root password."
  }
}

variable "tailscale_tags" {
  description = "Tailscale tags the droplet joins with. Each must exist in the tailnet policy tagOwners."
  type        = list(string)

  validation {
    condition     = length(var.tailscale_tags) > 0 && alltrue([for t in var.tailscale_tags : startswith(t, "tag:")])
    error_message = "Provide at least one tag, each starting with \"tag:\"."
  }
}
