locals {
  lab_vm_ids = concat(
    [module.vpx0.id, module.vpx1.id, azurerm_linux_virtual_machine.bastion.id],
    azurerm_linux_virtual_machine.agent[*].id,
  )
}

# Daily power-off (deallocate) of every lab VM, e.g. 18:00 Eastern.
# Start again with: az vm start --ids $(terraform output -json vm_ids | jq -r '.[]')
resource "azurerm_dev_test_global_vm_shutdown_schedule" "lab" {
  count              = var.auto_shutdown_enabled ? length(local.lab_vm_ids) : 0
  virtual_machine_id = local.lab_vm_ids[count.index]
  location           = data.azurerm_resource_group.lab.location
  enabled            = true

  daily_recurrence_time = var.auto_shutdown_time
  timezone              = var.auto_shutdown_timezone

  notification_settings {
    enabled = false
  }

  tags = var.tags
}
