output "vnet_id" {
  description = "Resource ID of the monitoring Virtual Network."
  value       = azurerm_virtual_network.main.id
}

output "public_subnet_id" {
  description = "Resource ID of snet-public."
  value       = azurerm_subnet.public.id
}

output "private_subnet_id" {
  description = "Resource ID of snet-private."
  value       = azurerm_subnet.private.id
}

output "public_nsg_id" {
  description = "Resource ID of nsg-public."
  value       = azurerm_network_security_group.public.id
}

output "private_nsg_id" {
  description = "Resource ID of nsg-private."
  value       = azurerm_network_security_group.private.id
}
