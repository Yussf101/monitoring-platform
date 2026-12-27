# Partial remote backend configuration — supply resource_group_name,
# storage_account_name, container_name, and key via backend.hcl
# (generated from terraform/bootstrap outputs).
terraform {
  backend "azurerm" {
    use_azuread_auth = true
  }
}
