variable "resource_group_name" {
  description = "Name of the persistent application Resource Group pre-created by terraform/bootstrap."
  type        = string
  default     = "rg-monitoring-platform"
}

variable "environment" {
  description = "Deployment environment governance tag."
  type        = string
  default     = "production"
}

variable "project_name" {
  description = "Project governance tag."
  type        = string
  default     = "monitoring-platform-v2"
}

variable "name_prefix" {
  description = "Short lowercase alphanumeric prefix (2-8 chars) for Key Vault and alert naming."
  type        = string
  default     = "mon"

  validation {
    condition     = can(regex("^[a-z0-9]{2,8}$", var.name_prefix))
    error_message = "name_prefix must be 2-8 lowercase alphanumeric characters."
  }
}

variable "dns_label_prefix" {
  description = "Lowercase prefix for the Azure Public IP DNS domain label."
  type        = string
  default     = "monitoring"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,20}$", var.dns_label_prefix))
    error_message = "dns_label_prefix must start with a lowercase letter and be 3-21 lowercase alphanumeric/hyphen characters."
  }
}

variable "backup_storage_prefix" {
  description = "Lowercase alphanumeric prefix (3-16 chars) for the PostgreSQL backup Storage Account."
  type        = string
  default     = "stmonbak"

  validation {
    condition     = can(regex("^[a-z0-9]{3,16}$", var.backup_storage_prefix))
    error_message = "backup_storage_prefix must be 3-16 lowercase alphanumeric characters."
  }
}

variable "backup_container_name" {
  description = "Private blob container name for daily PostgreSQL backups."
  type        = string
  default     = "pg-backups"
}

variable "vnet_cidr" {
  description = "Address space CIDR for vnet-monitoring."
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR block for snet-public."
  type        = string
  default     = "10.20.1.0/24"
}

variable "private_subnet_cidr" {
  description = "CIDR block for snet-private."
  type        = string
  default     = "10.20.2.0/24"
}

variable "core_vm_private_ip" {
  description = "Static private IPv4 address for the Core Monitoring VM."
  type        = string
  default     = "10.20.1.10"
}

variable "admin_cidr" {
  description = "Optional restricted administrator IPv4 CIDR (e.g. 203.0.113.10/32) allowed SSH to Core VM. Empty disables public SSH."
  type        = string
  default     = ""

  validation {
    condition = (
      var.admin_cidr == ""
      ? true
      : (
        !strcontains(trimspace(var.admin_cidr), ":") &&
        !contains(["*", "0.0.0.0/0", "::/0", "internet", "any"], lower(trimspace(var.admin_cidr))) &&
        can(cidrhost(trimspace(var.admin_cidr), 0)) &&
        try(tonumber(split("/", trimspace(var.admin_cidr))[1]) >= 8, false)
      )
    )
    error_message = "admin_cidr must be empty or a specific non-wildcard IPv4 CIDR (prefix >= /8); '*' and '0.0.0.0/0' are forbidden."
  }
}

variable "operator_ip" {
  description = "Optional operator public IPv4 address (or non-/31 CIDR) allowlisted on Key Vault and backup Storage Account firewalls."
  type        = string
  default     = ""

  validation {
    condition = (
      var.operator_ip == ""
      ? true
      : (
        !strcontains(trimspace(var.operator_ip), ":") && (
          strcontains(trimspace(var.operator_ip), "/")
          ? (can(cidrhost(trimspace(var.operator_ip), 0)) && try(tonumber(split("/", trimspace(var.operator_ip))[1]) != 31, false))
          : can(cidrhost("${trimspace(var.operator_ip)}/32", 0))
        )
      )
    )
    error_message = "operator_ip must be empty, a valid IPv4 address, or an IPv4 CIDR other than /31 (Azure Storage rejects /31)."
  }
}

variable "operator_principal_id" {
  description = "Optional Entra ID object ID of the human operator granted Key Vault Secrets Officer when infra is applied by CI SP. Defaults to the current Terraform caller."
  type        = string
  default     = ""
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
  description = "Size in GiB of the Managed Data Disk mounted at /srv/monitoring-data."
  type        = number
  default     = 32
}

variable "admin_username" {
  description = "Linux administrator username for SSH key login."
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key" {
  description = "SSH public key material for Core and Target Linux VMs."
  type        = string

  validation {
    condition     = can(regex("^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256) ", trimspace(var.ssh_public_key)))
    error_message = "ssh_public_key must be a valid OpenSSH public key (ssh-ed25519, ssh-rsa, or ecdsa-sha2-nistp256)."
  }
}

variable "github_repository" {
  description = "Public GitHub repository ('owner/repo') cloned to /opt/monitoring on the Core VM."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in 'owner/repo' format."
  }
}

variable "github_branch" {
  description = "Git branch checked out during Core VM initial bootstrap."
  type        = string
  default     = "main"
}

variable "image_repo" {
  description = "GHCR repository prefix (e.g. ghcr.io/<owner>/monitoring-platform-v2). Defaults to ghcr.io/<lower(github_repository)> when empty."
  type        = string
  default     = ""
}

variable "image_tag" {
  description = "Initial container image tag deployed during Core VM bootstrap."
  type        = string
  default     = "latest"
}

variable "github_cd_principal_id" {
  description = "Optional Entra ID Service Principal object ID for sp-monitoring-cd (granted Virtual Machine Contributor strictly on Core VM)."
  type        = string
  default     = ""
}

variable "alert_emails" {
  description = "Email addresses receiving Azure Monitor infrastructure alerts."
  type        = list(string)

  validation {
    condition = (
      length(var.alert_emails) > 0 &&
      alltrue([for email in var.alert_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", trimspace(email)))])
    )
    error_message = "alert_emails must contain at least one valid email address."
  }
}
