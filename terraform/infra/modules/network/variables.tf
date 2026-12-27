variable "location" {
  description = "Azure region for networking resources."
  type        = string
}

variable "resource_group_name" {
  description = "Name of the application Resource Group."
  type        = string
}

variable "vnet_cidr" {
  description = "Address space CIDR for the monitoring Virtual Network."
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR block for snet-public hosting the Core Monitoring VM."
  type        = string
  default     = "10.20.1.0/24"
}

variable "private_subnet_cidr" {
  description = "CIDR block for snet-private hosting private Target VMs."
  type        = string
  default     = "10.20.2.0/24"
}

variable "core_vm_private_ip" {
  description = "Static private IPv4 address of the Core Monitoring VM (used for NSG allowlists and UDR NAT next-hop)."
  type        = string
  default     = "10.20.1.10"
}

variable "admin_cidr" {
  description = "Optional restricted administrator IPv4 CIDR (e.g. 203.0.113.10/32) allowed SSH access to Core VM. Empty disables public SSH."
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

variable "tags" {
  description = "Common governance tags applied to networking resources."
  type        = map(string)
}
