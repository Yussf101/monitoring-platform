data "azurerm_client_config" "current" {}

resource "random_string" "kv_suffix" {
  count   = var.name_suffix == "" ? 1 : 0
  length  = 6
  upper   = false
  special = false
}

locals {
  effective_suffix            = var.name_suffix != "" ? var.name_suffix : random_string.kv_suffix[0].result
  key_vault_name              = var.key_vault_name != "" ? var.key_vault_name : "kv-${var.name_prefix}-${local.effective_suffix}"
  backup_storage_account_name = var.backup_storage_account_name != "" ? var.backup_storage_account_name : "${var.backup_storage_prefix}${local.effective_suffix}"
  trimmed_operator_ip         = trimspace(var.operator_ip)

  # Key Vault network_acls.ip_rules expects CIDR notation (/32 for single IPs),
  # whereas Azure Storage network_rules.ip_rules rejects /32 and requires bare IPv4.
  kv_operator_ip_rules = local.trimmed_operator_ip != "" ? [
    strcontains(local.trimmed_operator_ip, "/") ? local.trimmed_operator_ip : "${local.trimmed_operator_ip}/32"
  ] : []

  storage_operator_ip_rules = local.trimmed_operator_ip != "" ? [
    trimsuffix(local.trimmed_operator_ip, "/32")
  ] : []

  effective_operator_principal_id = var.operator_principal_id != "" ? var.operator_principal_id : data.azurerm_client_config.current.object_id
}

# Secrets are intentionally seeded out-of-band via ops/seed-keyvault-secrets.sh
# (zero azurerm_key_vault_secret resources here) so plaintext never enters tfstate.
resource "azurerm_key_vault" "main" {
  name                       = local.key_vault_name
  location                   = var.location
  resource_group_name        = var.resource_group_name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = true

  network_acls {
    default_action             = "Deny"
    bypass                     = "AzureServices"
    virtual_network_subnet_ids = [var.public_subnet_id]
    ip_rules                   = local.kv_operator_ip_rules
  }

  tags = var.tags
}

resource "azurerm_storage_account" "backups" {
  name                            = local.backup_storage_account_name
  resource_group_name             = var.resource_group_name
  location                        = var.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true

  blob_properties {
    delete_retention_policy {
      days = 7
    }
  }

  network_rules {
    default_action             = "Deny"
    bypass                     = ["AzureServices"]
    virtual_network_subnet_ids = [var.public_subnet_id]
    ip_rules                   = local.storage_operator_ip_rules
  }

  tags = var.tags
}

resource "azurerm_role_assignment" "operator_backup_blob_contributor" {
  scope                = azurerm_storage_account.backups.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "azurerm_storage_container" "pg_backups" {
  name                  = var.backup_container_name
  storage_account_id    = azurerm_storage_account.backups.id
  container_access_type = "private"

  depends_on = [azurerm_role_assignment.operator_backup_blob_contributor]
}

resource "azurerm_storage_management_policy" "backups_retention" {
  storage_account_id = azurerm_storage_account.backups.id

  rule {
    name    = "delete-pg-backups-after-14-days"
    enabled = true

    filters {
      prefix_match = ["${var.backup_container_name}/"]
      blob_types   = ["blockBlob"]
    }

    actions {
      base_blob {
        delete_after_days_since_modification_greater_than = 14
      }
    }
  }
}

# ------------------------------------------------------------------------------
# Least-Privilege RBAC Role Assignments
# ------------------------------------------------------------------------------
resource "azurerm_role_assignment" "core_vm_kv_secrets_user" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = var.core_vm_principal_id
}

resource "azurerm_role_assignment" "core_vm_backup_blob_contributor" {
  scope                = azurerm_storage_account.backups.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = var.core_vm_principal_id
}

resource "azurerm_role_assignment" "operator_kv_secrets_officer" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = local.effective_operator_principal_id
}

resource "azurerm_role_assignment" "github_cd_vm_contributor" {
  count                = var.github_cd_principal_id != "" ? 1 : 0
  scope                = var.core_vm_id
  role_definition_name = "Virtual Machine Contributor"
  principal_id         = var.github_cd_principal_id
}
