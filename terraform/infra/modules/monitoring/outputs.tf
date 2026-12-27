output "action_group_id" {
  description = "Resource ID of the Azure Monitor Action Group."
  value       = azurerm_monitor_action_group.ops.id
}

output "cpu_alert_id" {
  description = "Resource ID of the Core VM high CPU metric alert."
  value       = azurerm_monitor_metric_alert.core_cpu_high.id
}

output "memory_alert_id" {
  description = "Resource ID of the Core VM low available memory metric alert."
  value       = azurerm_monitor_metric_alert.core_memory_low.id
}
