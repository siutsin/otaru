output "clients" {
  value = {
    for k, v in unifi_client.this : k => {
      fixed_ip = v.fixed_ip
    }
  }
}

output "networks" {
  value = {
    for k, v in unifi_network.vlan : k => {
      id = v.id
    }
  }
}
