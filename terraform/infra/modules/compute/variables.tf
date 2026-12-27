variable "location" {
  description = "Azure region for compute resources."
  type        = string
}

variable "resource_group_name" {
  description = "Name of the application Resource Group."
  type        = string
}

variable "environment" {
  description = "Deployment environment label."
  type        = string
}

variable "public_subnet_id" {
  description = "Resource ID of snet-public."
  type        = string
}

variable "private_subnet_id" {
  description = "Resource ID of snet-private."
  type        = string
}

variable "private_subnet_cidr" {
  description = "CIDR block of snet-private (used for NAT rules and target static private IP assignment)."
  type        = string
  default     = "10.20.2.0/24"
}

variable "core_vm_private_ip" {
  description = "Static private IPv4 address for the Core Monitoring VM."
  type        = string
  default     = "10.20.1.10"
}

variable "dns_domain_name_label" {
  description = "Globally unique Azure Public IP DNS label (<label>.<location>.cloudapp.azure.com)."
  type        = string
}

variable "core_vm_size" {
  description = "Azure VM size for the Core Monitoring VM."
  type        = string
  default     = "Standard_B2s"
}

variable "target_vm_size" {
  description = "Azure VM size for Private Target VMs."
  type        = string
  default     = "Standard_B1s"
}

variable "target_vm_count" {
  description = "Number of private Target Linux VMs to provision (1 to 2)."
  type        = number
  default     = 1

  validation {
    condition     = var.target_vm_count >= 1 && var.target_vm_count <= 2 && floor(var.target_vm_count) == var.target_vm_count
    error_message = "target_vm_count must be an integer between 1 and 2."
  }
}

variable "data_disk_size_gb" {
  description = "Size in GiB of the dedicated Managed Data Disk mounted at /srv/monitoring-data."
  type        = number
  default     = 32

  validation {
    condition     = var.data_disk_size_gb >= 16 && var.data_disk_size_gb <= 256
    error_message = "data_disk_size_gb must be between 16 and 256 GiB."
  }
}

variable "admin_username" {
  description = "Linux administrator username for SSH key login."
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key" {
  description = "SSH public key material installed on Core and Target Linux VMs."
  type        = string
}

variable "github_repository" {
  description = "Public GitHub repository ('owner/repo') cloned to /opt/monitoring on the Core VM."
  type        = string
}

variable "github_branch" {
  description = "Git branch checked out during initial Core VM cloud-init bootstrap."
  type        = string
  default     = "main"
}

variable "key_vault_name" {
  description = "Azure Key Vault name written to /etc/monitoring/platform.env."
  type        = string
}

variable "backup_storage_account_name" {
  description = "PostgreSQL backup Storage Account name written to /etc/monitoring/platform.env."
  type        = string
}

variable "backup_container_name" {
  description = "PostgreSQL backup blob container name written to /etc/monitoring/platform.env."
  type        = string
  default     = "pg-backups"
}

variable "image_repo" {
  description = "Container registry repository prefix (e.g. ghcr.io/<owner>/monitoring-platform-v2)."
  type        = string
}

variable "image_tag" {
  description = "Initial container image tag deployed on Core VM bootstrap."
  type        = string
  default     = "latest"
}

variable "tags" {
  description = "Common governance tags applied to compute resources."
  type        = map(string)
}
