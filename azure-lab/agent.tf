# No public IP: egress to the Console service is via the NAT gateway;
# admin access is via the bastion (ssh <agent_admin_username>@10.20.1.20).
resource "azurerm_network_interface" "agent" {
  count               = var.deploy_agent ? 1 : 0
  name                = "${var.prefix}-nic-agent"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  ip_configuration {
    name                          = "management"
    subnet_id                     = azurerm_subnet.management.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.agent_ip
  }
}

resource "azurerm_linux_virtual_machine" "agent" {
  count               = var.deploy_agent ? 1 : 0
  name                = "${var.prefix}-agent"
  computer_name       = "${var.prefix}-agent"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  size                = var.agent_vm_size
  tags                = var.tags

  admin_username                  = var.agent_admin_username
  admin_password                  = var.agent_admin_password
  disable_password_authentication = false

  dynamic "admin_ssh_key" {
    for_each = toset([for k in var.ssh_public_keys : trimspace(k)])
    content {
      username   = var.agent_admin_username
      public_key = admin_ssh_key.value
    }
  }

  network_interface_ids = [azurerm_network_interface.agent[0].id]

  # Auto-registers the agent with the Console service on first boot.
  custom_data = base64encode("registeragent -serviceurl ${var.agent_service_url} -activationcode ${var.agent_activation_code}")

  os_disk {
    name                 = "${var.prefix}-agent-osdisk"
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "citrix"
    offer     = "netscaler_console_agent"
    sku       = "netscaler_agent_service"
    version   = var.agent_image_version
  }

  plan {
    publisher = "citrix"
    product   = "netscaler_console_agent"
    name      = "netscaler_agent_service"
  }

  boot_diagnostics {}

  depends_on = [
    azurerm_subnet_network_security_group_association.management,
    azurerm_subnet_nat_gateway_association.management, # agent needs egress to register
  ]

  lifecycle {
    precondition {
      condition     = var.agent_admin_password != null && var.agent_service_url != null && var.agent_activation_code != null
      error_message = "deploy_agent = true requires agent_admin_password, agent_service_url and agent_activation_code."
    }
    # Activation codes are single-use; don't rebuild the agent if they change.
    ignore_changes = [custom_data, source_image_reference]
  }
}
