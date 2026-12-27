resource "azurerm_monitor_action_group" "ops" {
  name                = "ag-${var.name_prefix}-${var.environment}"
  resource_group_name = var.resource_group_name
  short_name          = "monalerts"
  tags                = var.tags

  dynamic "email_receiver" {
    for_each = { for idx, email in distinct([for e in var.alert_emails : trimspace(e)]) : idx => email }
    content {
      name                    = "ops-email-${email_receiver.key}"
      email_address           = email_receiver.value
      use_common_alert_schema = true
    }
  }
}

resource "azurerm_monitor_metric_alert" "core_cpu_high" {
  name                = "alert-${var.name_prefix}-core-cpu-high"
  resource_group_name = var.resource_group_name
  scopes              = [var.core_vm_id]
  description         = "Triggers when Core Monitoring VM average CPU exceeds 85% over 5 minutes."
  severity            = 2
  frequency           = "PT1M"
  window_size         = "PT5M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.Compute/virtualMachines"
    metric_name      = "Percentage CPU"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 85
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }
}

resource "azurerm_monitor_metric_alert" "core_memory_low" {
  name                = "alert-${var.name_prefix}-core-memory-low"
  resource_group_name = var.resource_group_name
  scopes              = [var.core_vm_id]
  description         = "Triggers when Core Monitoring VM available memory drops below 600 MiB (629145600 bytes) over 5 minutes."
  severity            = 2
  frequency           = "PT1M"
  window_size         = "PT5M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.Compute/virtualMachines"
    metric_name      = "Available Memory Bytes"
    aggregation      = "Average"
    operator         = "LessThan"
    threshold        = 629145600
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }
}
