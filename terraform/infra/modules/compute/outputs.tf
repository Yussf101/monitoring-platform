output "core_vm_id" {
  description = "Resource ID of the Core Monitoring VM."
  value       = azurerm_linux_virtual_machine.core.id
}

output "core_vm_name" {
  description = "Name of the Core Monitoring VM."
  value       = azurerm_linux_virtual_machine.core.name
}

output "core_vm_principal_id" {
  description = "System-Assigned Managed Identity principal ID of the Core Monitoring VM."
  value       = azurerm_linux_virtual_machine.core.identity[0].principal_id
}

output "core_vm_public_ip" {
  description = "Static Public IPv4 address of the Core Monitoring VM."
  value       = azurerm_public_ip.core.ip_address
}

output "core_vm_fqdn" {
  description = "Azure-managed FQDN of the Core Monitoring VM Public IP."
  value       = azurerm_public_ip.core.fqdn
}

output "core_vm_private_ip" {
  description = "Static private IPv4 address of the Core Monitoring VM."
  value       = var.core_vm_private_ip
}

output "target_vm_private_ips" {
  description = "Map of private Target VM names to their static private IPv4 addresses."
  value = {
    for spec in local.target_vm_specs : spec.name => spec.ip_address
  }
}
