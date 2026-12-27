variable "location" {
  description = "Azure region for persistent bootstrap resources and the application Resource Group."
  type        = string
  default     = "westeurope"
}

variable "environment" {
  description = "Deployment environment governance tag."
  type        = string
  default     = "production"
}

variable "project_name" {
  description = "Project governance tag applied across persistent resources."
  type        = string
  default     = "monitoring-platform-v2"
}

variable "tfstate_resource_group_name" {
  description = "Name of the persistent Resource Group holding remote Terraform state."
  type        = string
  default     = "rg-monitoring-tfstate"
}

variable "app_resource_group_name" {
  description = "Name of the persistent Resource Group scoped for ephemeral application infrastructure."
  type        = string
  default     = "rg-monitoring-platform"
}

variable "tfstate_storage_account_prefix" {
  description = "Lowercase alphanumeric prefix (3-16 chars) for the globally unique tfstate Storage Account name."
  type        = string
  default     = "stmontfstate"

  validation {
    condition     = can(regex("^[a-z0-9]{3,16}$", var.tfstate_storage_account_prefix))
    error_message = "tfstate_storage_account_prefix must be 3-16 lowercase alphanumeric characters."
  }
}

variable "tfstate_container_name" {
  description = "Private blob container name storing Terraform state files."
  type        = string
  default     = "tfstate"
}

variable "operator_ip" {
  description = "Optional operator public IPv4 address (or non-/31 CIDR) allowlisted in the tfstate Storage Account firewall."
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

variable "allowed_tfstate_ips" {
  description = "Additional public IPv4 addresses or non-/31 CIDRs (e.g. CI runner IPs) allowlisted on the tfstate Storage Account firewall."
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for ip in var.allowed_tfstate_ips : (
        !strcontains(trimspace(ip), ":") && (
          strcontains(trimspace(ip), "/")
          ? (can(cidrhost(trimspace(ip), 0)) && try(tonumber(split("/", trimspace(ip))[1]) != 31, false))
          : can(cidrhost("${trimspace(ip)}/32", 0))
        )
      )
    ])
    error_message = "Each entry in allowed_tfstate_ips must be a valid IPv4 address or IPv4 CIDR other than /31 (Azure Storage rejects /31)."
  }
}

variable "manage_github_oidc" {
  description = "Create Entra ID OIDC applications, service principals, and federated credentials for GitHub Actions. Set false on tenants restricting app registration."
  type        = bool
  default     = true
}

variable "github_repository" {
  description = "GitHub repository in 'owner/repo' format authorized for OIDC token exchange."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in 'owner/repo' format."
  }
}

variable "github_cd_principal_id" {
  description = "Existing Entra ID Service Principal object ID for CD when manage_github_oidc is false."
  type        = string
  default     = ""
}

variable "github_infra_principal_id" {
  description = "Existing Entra ID Service Principal object ID for Terraform infra workflows when manage_github_oidc is false."
  type        = string
  default     = ""
}

variable "monthly_budget_amount" {
  description = "Monthly FinOps spending budget threshold (USD) on the application Resource Group."
  type        = number
  default     = 5

  validation {
    condition     = var.monthly_budget_amount > 0
    error_message = "monthly_budget_amount must be greater than zero."
  }
}

variable "budget_start_date" {
  description = "RFC3339 first-of-month UTC timestamp when the monthly budget tracking period starts."
  type        = string
  default     = "2026-12-01T00:00:00Z"

  validation {
    condition     = can(regex("^[0-9]{4}-[0-9]{2}-01T00:00:00Z$", var.budget_start_date))
    error_message = "budget_start_date must be the first day of a month in RFC3339 UTC format (YYYY-MM-01T00:00:00Z)."
  }
}

variable "alert_emails" {
  description = "Email addresses receiving FinOps budget threshold notifications."
  type        = list(string)

  validation {
    condition = (
      length(var.alert_emails) > 0 &&
      alltrue([for email in var.alert_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", trimspace(email)))])
    )
    error_message = "alert_emails must contain at least one valid email address."
  }
}
