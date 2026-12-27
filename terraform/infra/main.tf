data "azurerm_resource_group" "app" {
  name = var.resource_group_name
}

# Shared 6-character random suffix breaks destroy/apply purge-protection name
# collisions on Key Vault and prevents a module cycle between compute & security.
resource "random_string" "kv_suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  env_short                   = substr(replace(lower(var.environment), "/[^a-z0-9]/", ""), 0, 4)
  key_vault_name              = "kv-${var.name_prefix}-${local.env_short}-${random_string.kv_suffix.result}"
  backup_storage_account_name = "${var.backup_storage_prefix}${random_string.kv_suffix.result}"
  dns_domain_name_label       = "${var.dns_label_prefix}-${local.env_short}-${random_string.kv_suffix.result}"
  effective_image_repo        = var.image_repo != "" ? lower(var.image_repo) : "ghcr.io/${lower(var.github_repository)}"

  common_tags = {
    Environment = var.environment
    Project     = var.project_name
    ManagedBy   = "Terraform"
  }
}

module "network" {
  source = "./modules/network"

  location            = data.azurerm_resource_group.app.location
  resource_group_name = data.azurerm_resource_group.app.name
  vnet_cidr           = var.vnet_cidr
  public_subnet_cidr  = var.public_subnet_cidr
  private_subnet_cidr = var.private_subnet_cidr
  core_vm_private_ip  = var.core_vm_private_ip
  admin_cidr          = var.admin_cidr
  tags                = local.common_tags
}

module "compute" {
  source = "./modules/compute"

  location                    = data.azurerm_resource_group.app.location
  resource_group_name         = data.azurerm_resource_group.app.name
  environment                 = var.environment
  public_subnet_id            = module.network.public_subnet_id
  private_subnet_id           = module.network.private_subnet_id
  private_subnet_cidr         = var.private_subnet_cidr
  core_vm_private_ip          = var.core_vm_private_ip
  dns_domain_name_label       = local.dns_domain_name_label
  core_vm_size                = var.core_vm_size
  target_vm_size              = var.target_vm_size
  target_vm_count             = var.target_vm_count
  data_disk_size_gb           = var.data_disk_size_gb
  admin_username              = var.admin_username
  ssh_public_key              = var.ssh_public_key
  github_repository           = var.github_repository
  github_branch               = var.github_branch
  key_vault_name              = local.key_vault_name
  backup_storage_account_name = local.backup_storage_account_name
  backup_container_name       = var.backup_container_name
  image_repo                  = local.effective_image_repo
  image_tag                   = var.image_tag
  tags                        = local.common_tags
}

module "security" {
  source = "./modules/security"

  location                    = data.azurerm_resource_group.app.location
  resource_group_name         = data.azurerm_resource_group.app.name
  name_prefix                 = var.name_prefix
  name_suffix                 = random_string.kv_suffix.result
  key_vault_name              = local.key_vault_name
  backup_storage_prefix       = var.backup_storage_prefix
  backup_storage_account_name = local.backup_storage_account_name
  backup_container_name       = var.backup_container_name
  public_subnet_id            = module.network.public_subnet_id
  operator_ip                 = var.operator_ip
  operator_principal_id       = var.operator_principal_id
  core_vm_id                  = module.compute.core_vm_id
  core_vm_principal_id        = module.compute.core_vm_principal_id
  github_cd_principal_id      = var.github_cd_principal_id
  tags                        = local.common_tags
}

module "monitoring" {
  source = "./modules/monitoring"

  resource_group_name = data.azurerm_resource_group.app.name
  name_prefix         = var.name_prefix
  environment         = var.environment
  core_vm_id          = module.compute.core_vm_id
  alert_emails        = var.alert_emails
  tags                = local.common_tags
}
