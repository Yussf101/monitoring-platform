provider "azurerm" {
  features {}

  # Storage account disables shared keys; use Entra ID RBAC for data-plane operations.
  storage_use_azuread = true
}

provider "azuread" {}
