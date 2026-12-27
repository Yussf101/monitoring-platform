variable "resource_group_name" {
  description = "Name of the application Resource Group."
  type        = string
}

variable "name_prefix" {
  description = "Prefix used for Azure Monitor resource names."
  type        = string
}

variable "environment" {
  description = "Deployment environment name."
  type        = string
}

variable "core_vm_id" {
  description = "Resource ID of the Core Monitoring VM targeted by metric alerts."
  type        = string
}

variable "alert_email" {
  description = "Email address receiving Azure Monitor infrastructure alerts."
  type        = string
}

variable "tags" {
  description = "Common governance tags applied to monitoring resources."
  type        = map(string)
}
