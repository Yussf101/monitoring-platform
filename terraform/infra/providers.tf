provider "azurerm" {
  features {
    key_vault {
      purge_soft_delete_on_destroy    = false
      recover_soft_deleted_key_vaults = true
    }
  }

  # Backup storage account disables shared keys; use Entra ID RBAC for data-plane calls.
  storage_use_azuread = true
}
