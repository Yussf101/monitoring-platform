output "tfstate_resource_group_name" {
  description = "Name of the Resource Group hosting the remote Terraform state Storage Account."
  value       = azurerm_resource_group.tfstate.name
}

output "tfstate_storage_account_name" {
  description = "Globally unique name of the remote Terraform state Storage Account."
  value       = azurerm_storage_account.tfstate.name
}

output "tfstate_container_name" {
  description = "Name of the private blob container holding Terraform state."
  value       = azurerm_storage_container.tfstate.name
}

output "app_resource_group_name" {
  description = "Name of the persistent Resource Group scoped for ephemeral application infrastructure."
  value       = azurerm_resource_group.app.name
}

output "github_cd_client_id" {
  description = "Application (client) ID of sp-monitoring-cd for GitHub Actions AZURE_CD_CLIENT_ID."
  value       = local.github_cd_client_id
}

output "github_cd_principal_id" {
  description = "Service Principal object ID of sp-monitoring-cd passed into terraform/infra for VM-scoped RBAC."
  value       = local.github_cd_principal_id
}

output "github_infra_client_id" {
  description = "Application (client) ID of sp-monitoring-infra for GitHub Actions AZURE_INFRA_CLIENT_ID."
  value       = local.github_infra_client_id
}

output "github_infra_principal_id" {
  description = "Service Principal object ID of sp-monitoring-infra."
  value       = local.github_infra_principal_id
}

output "backend_hcl_snippet" {
  description = "Partial backend.hcl configuration snippet for initializing terraform/infra with Entra ID RBAC auth."
  value       = <<-EOT
    resource_group_name  = "${azurerm_resource_group.tfstate.name}"
    storage_account_name = "${azurerm_storage_account.tfstate.name}"
    container_name       = "${azurerm_storage_container.tfstate.name}"
    key                  = "infra/terraform.tfstate"
    use_azuread_auth     = true
  EOT
}
