terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

variable "name" { type = string }
variable "location" { type = string }
variable "resource_group_name" { type = string }
variable "zone" { type = string }
variable "size" { type = string }
variable "tags" { type = map(string) }
variable "admin_username" { type = string }
variable "admin_password" {
  type      = string
  sensitive = true
}
variable "ssh_public_keys" {
  type    = list(string)
  default = []
}
variable "custom_data" {
  type      = string
  sensitive = true
}
variable "network_interface_ids" {
  description = "First NIC is management (NSIP)."
  type        = list(string)
}
variable "image_offer" { type = string }
variable "image_sku" { type = string }
variable "image_version" { type = string }
variable "auto_shutdown_enabled" {
  type    = bool
  default = true
}
variable "auto_shutdown_time" {
  type    = string
  default = "1800"
}
variable "auto_shutdown_timezone" {
  type    = string
  default = "Eastern Standard Time"
}

resource "azurerm_linux_virtual_machine" "this" {
  name                = var.name
  computer_name       = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  size                = var.size
  zone                = var.zone
  tags                = var.tags

  admin_username                  = var.admin_username
  admin_password                  = var.admin_password
  disable_password_authentication = false

  dynamic "admin_ssh_key" {
    for_each = toset([for k in var.ssh_public_keys : trimspace(k)])
    content {
      username   = var.admin_username
      public_key = admin_ssh_key.value
    }
  }

  network_interface_ids = var.network_interface_ids
  custom_data           = base64encode(var.custom_data)

  os_disk {
    name                 = "${var.name}-osdisk"
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "citrix"
    offer     = var.image_offer
    sku       = var.image_sku
    version   = var.image_version
  }

  plan {
    publisher = "citrix"
    product   = var.image_offer
    name      = var.image_sku
  }

  # Managed boot diagnostics -> enables Azure serial console for troubleshooting.
  boot_diagnostics {}

  lifecycle {
    # Firmware is upgraded in place via Console; never let a changed image
    # version or pre-boot config force a VM rebuild.
    ignore_changes = [source_image_reference, custom_data]
  }
}

resource "azurerm_dev_test_global_vm_shutdown_schedule" "this" {
  count              = var.auto_shutdown_enabled ? 1 : 0
  virtual_machine_id = azurerm_linux_virtual_machine.this.id
  location           = var.location
  enabled            = true

  daily_recurrence_time = var.auto_shutdown_time
  timezone              = var.auto_shutdown_timezone

  notification_settings {
    enabled = false
  }

  tags = var.tags
}

output "id" { value = azurerm_linux_virtual_machine.this.id }
output "name" { value = azurerm_linux_virtual_machine.this.name }
