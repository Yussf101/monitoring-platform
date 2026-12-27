variable "location" {
  description = "Azure region for Key Vault and backup Storage Account."
  type        = string
}

variable "resource_group_name" {
  description = "Name of the application Resource Group."
  type        = string
}

variable "name_prefix" {
  description = "Short alphanumeric prefix used for Key Vault naming."
  type        = string
}

variable "name_suffix" {
  description = "Optional 6-character random suffix supplied by root module to break compute/security cycles."
  type        = string
  default     = ""
}

variable "key_vault_name" {
  description = "Optional explicit Key Vault name override."
  type        = string
  default     = ""
}

variable "backup_storage_prefix" {
  description = "Lowercase alphanumeric prefix for the PostgreSQL backup Storage Account."
  type        = string
  default     = "stmonbak"
}

variable "backup_storage_account_name" {
  description = "Optional explicit backup Storage Account name override."
  type        = string
  default     = ""
}

variable "backup_container_name" {
  description = "Private blob container name for automated PostgreSQL backups."
  type        = string
  default     = "pg-backups"
}

variable "public_subnet_id" {
  description = "Resource ID of snet-public allowlisted on Key Vault and backup Storage Account firewalls."
  type        = string
}

variable "operator_ip" {
  description = "Optional operator public IPv4 address (or non-/31 CIDR) allowlisted on Key Vault and backup Storage Account firewalls."
  type        = string
  default     = ""
}

variable "operator_principal_id" {
  description = "Optional Entra ID object ID of the human operator granted Key Vault Secrets Officer (falls back to current caller object ID)."
  type        = string
  default     = ""
}

variable "core_vm_id" {
  description = "Resource ID of the Core Monitoring VM (scope for optional CD VM Contributor role)."
  type        = string
}

variable "core_vm_principal_id" {
  description = "Principal ID of the Core Monitoring VM System-Assigned Managed Identity."
  type        = string
}

variable "github_cd_principal_id" {
  description = "Optional Entra ID Service Principal object ID for sp-monitoring-cd (receives Virtual Machine Contributor strictly on Core VM)."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Common governance tags applied to security resources."
  type        = map(string)
}
