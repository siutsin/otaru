variable "acl" {
  description = "Tailnet policy file as HuJSON text, comments included"
  type        = string
}

variable "nameservers" {
  description = "Global DNS nameservers"
  type        = list(string)
  sensitive   = true
}

variable "magic_dns" {
  description = "Enable MagicDNS"
  type        = bool
  default     = true
}

variable "override_local_dns" {
  description = "Use the global nameservers instead of each device's local DNS"
  type        = bool
  default     = false
}

variable "devices" {
  description = "Devices to manage, keyed by a short name. Hostnames and node IDs are private, so the unit reads this from tfconfig."
  type = map(object({
    id                  = string
    tags                = list(string)
    key_expiry_disabled = bool
    routes              = list(string)
    authorized          = bool
  }))
}
