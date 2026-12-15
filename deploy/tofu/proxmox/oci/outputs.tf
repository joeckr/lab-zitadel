output "container_id" {
  description = "Proxmox VE VMID of the provisioned OCI LXC container"
  value       = proxmox_virtual_environment_container.zitadel.id
}

output "hostname" {
  description = "Configured hostname of the OCI LXC container"
  value       = var.hostname
}

output "node_name" {
  description = "Proxmox VE node hosting the OCI LXC container"
  value       = proxmox_virtual_environment_container.zitadel.node_name
}

output "oci_image_id" {
  description = "Proxmox datastore volume ID of the pulled OCI image"
  value       = proxmox_oci_image.zitadel.id
}

output "ipv4_addresses" {
  description = "IPv4 addresses reported by the container network interfaces"
  value       = proxmox_virtual_environment_container.zitadel.ipv4
}
