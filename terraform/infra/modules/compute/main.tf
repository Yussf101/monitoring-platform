locals {
  target_vm_specs = [
    for idx in range(var.target_vm_count) : {
      name       = format("vm-target-%02d", idx + 1)
      ip_address = cidrhost(var.private_subnet_cidr, 11 + idx)
    }
  ]

  registered_targets = concat(
    [
      {
        name        = "vm-monitoring-core"
        ip_address  = var.core_vm_private_ip
        port        = 9100
        os_type     = "linux"
        environment = var.environment
        ssh_user    = var.admin_username
        is_active   = true
      }
    ],
    [
      for spec in local.target_vm_specs : {
        name        = spec.name
        ip_address  = spec.ip_address
        port        = 9100
        os_type     = "linux"
        environment = var.environment
        ssh_user    = var.admin_username
        is_active   = true
      }
    ]
  )

  targets_json = jsonencode({
    targets = local.registered_targets
  })
}

# ------------------------------------------------------------------------------
# Core Monitoring VM (Public Subnet, Static IP + Free Azure DNS Label, NAT)
# ------------------------------------------------------------------------------
resource "azurerm_public_ip" "core" {
  name                = "pip-monitoring-core"
  location            = var.location
  resource_group_name = var.resource_group_name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = var.dns_domain_name_label
  tags                = var.tags
}

resource "azurerm_network_interface" "core" {
  name                  = "nic-monitoring-core"
  location              = var.location
  resource_group_name   = var.resource_group_name
  ip_forwarding_enabled = true
  tags                  = var.tags

  ip_configuration {
    name                          = "internal"
    subnet_id                     = var.public_subnet_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.core_vm_private_ip
    public_ip_address_id          = azurerm_public_ip.core.id
  }
}

resource "azurerm_linux_virtual_machine" "core" {
  name                            = "vm-monitoring-core"
  resource_group_name             = var.resource_group_name
  location                        = var.location
  size                            = var.core_vm_size
  admin_username                  = var.admin_username
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.core.id]
  tags                            = var.tags

  admin_ssh_key {
    username   = var.admin_username
    public_key = var.ssh_public_key
  }

  identity {
    type = "SystemAssigned"
  }

  os_disk {
    name                 = "osdisk-monitoring-core"
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/templates/cloud-init-core.yaml.tftpl", {
    core_vm_private_ip     = var.core_vm_private_ip
    private_subnet_cidr    = var.private_subnet_cidr
    github_repository      = var.github_repository
    github_branch          = var.github_branch
    key_vault_name         = var.key_vault_name
    site_address           = azurerm_public_ip.core.fqdn
    backup_storage_account = var.backup_storage_account_name
    backup_container       = var.backup_container_name
    image_repo             = lower(var.image_repo)
    image_tag              = var.image_tag
    targets_json           = local.targets_json
  }))
}

resource "azurerm_managed_disk" "core_data" {
  name                 = "disk-monitoring-core-data"
  location             = var.location
  resource_group_name  = var.resource_group_name
  storage_account_type = "Standard_LRS"
  create_option        = "Empty"
  disk_size_gb         = var.data_disk_size_gb
  tags                 = var.tags
}

resource "azurerm_virtual_machine_data_disk_attachment" "core_data" {
  managed_disk_id    = azurerm_managed_disk.core_data.id
  virtual_machine_id = azurerm_linux_virtual_machine.core.id
  lun                = 0
  caching            = "ReadWrite"
}

# ------------------------------------------------------------------------------
# Private Target Linux VMs (Private Subnet, ZERO Public IP, Node Exporter :9100)
# ------------------------------------------------------------------------------
resource "azurerm_network_interface" "target" {
  count               = var.target_vm_count
  name                = "nic-${local.target_vm_specs[count.index].name}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  ip_configuration {
    name                          = "internal"
    subnet_id                     = var.private_subnet_id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.target_vm_specs[count.index].ip_address
  }
}

resource "azurerm_linux_virtual_machine" "target" {
  count                           = var.target_vm_count
  name                            = local.target_vm_specs[count.index].name
  resource_group_name             = var.resource_group_name
  location                        = var.location
  size                            = var.target_vm_size
  admin_username                  = var.admin_username
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.target[count.index].id]
  tags                            = var.tags

  admin_ssh_key {
    username   = var.admin_username
    public_key = var.ssh_public_key
  }

  os_disk {
    name                 = "osdisk-${local.target_vm_specs[count.index].name}"
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/templates/cloud-init-target.yaml.tftpl", {}))
}
