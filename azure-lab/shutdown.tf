#############################################
# Daily power-off (deallocate) of every lab VM at auto_shutdown_time
# (default 18:00 Eastern, DST-aware).
#
# Each VM has its own schedule resource that depends only on that VM, so a
# failure creating one VM never leaves the others running without a schedule.
# The VPX schedules live in modules/vpx, the web servers' in web.tf and the
# demo desktop's in desktop.tf.
#
# Start again with: az vm start --ids $(terraform output -json vm_ids | jq -r '.[]')
#############################################

locals {
  lab_vm_ids = concat(
    [for m in concat(module.vpx0, module.vpx1) : m.id],
    [azurerm_linux_virtual_machine.bastion.id],
    azurerm_linux_virtual_machine.agent[*].id,
    azurerm_linux_virtual_machine.web[*].id,
    azurerm_windows_virtual_machine.desktop[*].id,
  )
}

resource "azurerm_dev_test_global_vm_shutdown_schedule" "bastion" {
  count              = var.auto_shutdown_enabled ? 1 : 0
  virtual_machine_id = azurerm_linux_virtual_machine.bastion.id
  location           = data.azurerm_resource_group.lab.location
  enabled            = true

  daily_recurrence_time = var.auto_shutdown_time
  timezone              = var.auto_shutdown_timezone

  notification_settings {
    enabled = false
  }

  tags = var.tags
}

resource "azurerm_dev_test_global_vm_shutdown_schedule" "agent" {
  count              = var.auto_shutdown_enabled && var.deploy_agent ? 1 : 0
  virtual_machine_id = azurerm_linux_virtual_machine.agent[0].id
  location           = data.azurerm_resource_group.lab.location
  enabled            = true

  daily_recurrence_time = var.auto_shutdown_time
  timezone              = var.auto_shutdown_timezone

  notification_settings {
    enabled = false
  }

  tags = var.tags
}
