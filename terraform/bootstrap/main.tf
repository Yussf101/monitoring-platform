data "azurerm_client_config" "current" {}

data "azuread_client_config" "current" {
  count = var.manage_github_oidc ? 1 : 0
}

locals {
  # Azure Storage network_rules.ip_rules rejects /32 suffixes; normalize single IPs to bare IPv4.
  tfstate_ip_rules = distinct([
    for ip in compact(concat(var.allowed_tfstate_ips, [var.operator_ip])) :
    trimsuffix(trimspace(ip), "/32")
  ])

  github_cd_client_id        = var.manage_github_oidc ? azuread_application.github_cd[0].client_id : ""
  github_cd_principal_id     = var.manage_github_oidc ? azuread_service_principal.github_cd[0].object_id : var.github_cd_principal_id
  github_infra_client_id     = var.manage_github_oidc ? azuread_application.github_infra[0].client_id : ""
  github_infra_principal_id  = var.manage_github_oidc ? azuread_service_principal.github_infra[0].object_id : var.github_infra_principal_id
  has_github_infra_principal = var.manage_github_oidc || var.github_infra_principal_id != ""
}

resource "random_string" "tfstate_suffix" {
  length  = 6
  upper   = false
  special = false
}

resource "azurerm_resource_group" "tfstate" {
  name     = var.tfstate_resource_group_name
  location = var.location

  tags = {
    Environment = var.environment
    Project     = var.project_name
    ManagedBy   = "Terraform"
  }
}

# Pre-created here so sp-monitoring-infra receives RG-scoped RBAC rather than
# subscription-wide privileges, while terraform/infra destroys workloads safely.
resource "azurerm_resource_group" "app" {
  name     = var.app_resource_group_name
  location = var.location

  tags = {
    Environment = var.environment
    Project     = var.project_name
    ManagedBy   = "Terraform"
  }
}

resource "azurerm_storage_account" "tfstate" {
  name                            = "${var.tfstate_storage_account_prefix}${random_string.tfstate_suffix.result}"
  resource_group_name             = azurerm_resource_group.tfstate.name
  location                        = azurerm_resource_group.tfstate.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true

  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days = 7
    }
  }

  network_rules {
    default_action = "Deny"
    bypass         = ["AzureServices"]
    ip_rules       = local.tfstate_ip_rules
  }

  tags = {
    Environment = var.environment
    Project     = var.project_name
    ManagedBy   = "Terraform"
  }
}

resource "azurerm_role_assignment" "operator_tfstate_blob_contributor" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "azurerm_storage_container" "tfstate" {
  name                  = var.tfstate_container_name
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"

  depends_on = [azurerm_role_assignment.operator_tfstate_blob_contributor]
}

# ------------------------------------------------------------------------------
# Dual Least-Privilege Entra ID OIDC Identities for GitHub Actions
# - sp-monitoring-cd: Zero RG/tfstate roles here; scoped strictly to Core VM in infra/
# - sp-monitoring-infra: Scoped strictly to tfstate storage + rg-monitoring-platform
# ------------------------------------------------------------------------------
resource "azuread_application" "github_cd" {
  count        = var.manage_github_oidc ? 1 : 0
  display_name = "sp-monitoring-cd"
  owners       = [data.azuread_client_config.current[0].object_id]
}

resource "azuread_service_principal" "github_cd" {
  count     = var.manage_github_oidc ? 1 : 0
  client_id = azuread_application.github_cd[0].client_id
  owners    = [data.azuread_client_config.current[0].object_id]
}

resource "azuread_application_federated_identity_credential" "github_cd_main" {
  count          = var.manage_github_oidc ? 1 : 0
  application_id = azuread_application.github_cd[0].id
  display_name   = "github-cd-main"
  description    = "GitHub Actions CD workflow on main branch."
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "repo:${var.github_repository}:ref:refs/heads/main"
}

resource "azuread_application" "github_infra" {
  count        = var.manage_github_oidc ? 1 : 0
  display_name = "sp-monitoring-infra"
  owners       = [data.azuread_client_config.current[0].object_id]
}

resource "azuread_service_principal" "github_infra" {
  count     = var.manage_github_oidc ? 1 : 0
  client_id = azuread_application.github_infra[0].client_id
  owners    = [data.azuread_client_config.current[0].object_id]
}

resource "azuread_application_federated_identity_credential" "github_infra_pr" {
  count          = var.manage_github_oidc ? 1 : 0
  application_id = azuread_application.github_infra[0].id
  display_name   = "github-infra-pull-request"
  description    = "GitHub Actions Terraform plan workflow on pull requests."
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "repo:${var.github_repository}:pull_request"
}

resource "azuread_application_federated_identity_credential" "github_infra_prod" {
  count          = var.manage_github_oidc ? 1 : 0
  application_id = azuread_application.github_infra[0].id
  display_name   = "github-infra-production"
  description    = "GitHub Actions Terraform apply/destroy workflow in production environment."
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "repo:${var.github_repository}:environment:production"
}

resource "azurerm_role_assignment" "github_infra_tfstate_blob" {
  count                = local.has_github_infra_principal ? 1 : 0
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = local.github_infra_principal_id
}

resource "azurerm_role_assignment" "github_infra_app_contributor" {
  count                = local.has_github_infra_principal ? 1 : 0
  scope                = azurerm_resource_group.app.id
  role_definition_name = "Contributor"
  principal_id         = local.github_infra_principal_id
}

resource "azurerm_role_assignment" "github_infra_app_rbac_admin" {
  count                = local.has_github_infra_principal ? 1 : 0
  scope                = azurerm_resource_group.app.id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = local.github_infra_principal_id
}

# ------------------------------------------------------------------------------
# FinOps Budget Alert on Application Resource Group
# ------------------------------------------------------------------------------
resource "azurerm_consumption_budget_resource_group" "app" {
  name              = "budget-${var.project_name}-${var.environment}"
  resource_group_id = azurerm_resource_group.app.id
  amount            = var.monthly_budget_amount
  time_grain        = "Monthly"

  time_period {
    start_date = var.budget_start_date
  }

  notification {
    enabled        = true
    threshold      = 50
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = [var.alert_email]
  }

  notification {
    enabled        = true
    threshold      = 80
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = [var.alert_email]
  }

  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_emails = [var.alert_email]
  }

  lifecycle {
    ignore_changes = [time_period[0].start_date]
  }
}
