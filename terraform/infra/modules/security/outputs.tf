output "key_vault_id" {
  description = "Resource ID of the Azure Key Vault."
  value       = azurerm_key_vault.main.id
}

output "key_vault_name" {
  description = "Globally unique name of the Azure Key Vault."
  value       = azurerm_key_vault.main.name
}

output "backup_storage_account_id" {
  description = "Resource ID of the PostgreSQL backup Storage Account."
  value       = azurerm_storage_account.backups.id
}

output "backup_storage_account_name" {
  description = "Globally unique name of the PostgreSQL backup Storage Account."
  value       = azurerm_storage_account.backups.name
}

output "backup_container_name" {
  description = "Name of the private PostgreSQL backup blob container."
  value       = azurerm_storage_container.pg_backups.name
}
