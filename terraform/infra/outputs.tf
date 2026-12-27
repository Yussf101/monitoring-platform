output "app_url" {
  description = "Public HTTPS URL of the Monitoring Platform served by Caddy."
  value       = "https://${module.compute.core_vm_fqdn}"
}

output "core_vm_public_ip" {
  description = "Static Public IPv4 address of the Core Monitoring VM."
  value       = module.compute.core_vm_public_ip
}

output "core_vm_fqdn" {
  description = "Azure-managed FQDN of the Core Monitoring VM."
  value       = module.compute.core_vm_fqdn
}

output "core_vm_name" {
  description = "Name of the Core Monitoring VM."
  value       = module.compute.core_vm_name
}

output "core_vm_private_ip" {
  description = "Static private IPv4 address of the Core Monitoring VM."
  value       = module.compute.core_vm_private_ip
}

output "target_vm_private_ips" {
  description = "Map of private Target VM names to their static private IPv4 addresses."
  value       = module.compute.target_vm_private_ips
}

output "key_vault_name" {
  description = "Globally unique name of the Azure Key Vault for runtime secrets."
  value       = module.security.key_vault_name
}

output "backup_storage_account_name" {
  description = "Globally unique name of the PostgreSQL backup Storage Account."
  value       = module.security.backup_storage_account_name
}

output "backup_container_name" {
  description = "Name of the private PostgreSQL backup blob container."
  value       = module.security.backup_container_name
}

output "resource_group_name" {
  description = "Name of the Azure Resource Group hosting the application infrastructure."
  value       = data.azurerm_resource_group.app.name
}
