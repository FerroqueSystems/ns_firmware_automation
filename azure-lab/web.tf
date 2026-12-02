#############################################
# Backend web servers: two minimal Ubuntu VMs running Apache with the
# Driftwood Ale Works site, in snet-private next to the NetScaler SNIPs.
# The NetScaler LB vserver on the VIP balances across them; they have no
# public IPs. Outbound (apt, git) goes through the NAT gateway.
#############################################

locals {
  web_count = var.deploy_web_servers ? 2 : 0
  web_ip    = [cidrhost(var.private_subnet_prefix, 20), cidrhost(var.private_subnet_prefix, 21)]
}

# The same NAT gateway as snet-mgmt. The VPX private NICs share this subnet,
# but the VPXs route their own outbound traffic via the management NIC.
resource "azurerm_subnet_nat_gateway_association" "private" {
  count          = var.deploy_web_servers ? 1 : 0
  subnet_id      = azurerm_subnet.private.id
  nat_gateway_id = azurerm_nat_gateway.lab.id
}

resource "azurerm_network_interface" "web" {
  count               = local.web_count
  name                = "${var.prefix}-nic-web${count.index}"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  ip_configuration {
    name                          = "private"
    subnet_id                     = azurerm_subnet.private.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.web_ip[count.index]
  }
}

resource "azurerm_linux_virtual_machine" "web" {
  count               = local.web_count
  name                = "${var.prefix}-web${count.index}"
  computer_name       = "${var.prefix}-web${count.index}"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  zone                = var.adc_zones[count.index]
  size                = var.web_vm_size
  tags                = merge(var.tags, { role = "web" })

  admin_username                  = var.bastion_admin_username
  disable_password_authentication = true

  dynamic "admin_ssh_key" {
    for_each = toset([for k in var.ssh_public_keys : trimspace(k)])
    content {
      username   = var.bastion_admin_username
      public_key = admin_ssh_key.value
    }
  }

  network_interface_ids = [azurerm_network_interface.web[count.index].id]

  custom_data = base64encode(templatefile("${path.module}/web/cloud-init.yaml.tftpl", {
    content_repo = var.web_content_repo
    content_ref  = var.web_content_ref
    apache_conf = templatefile("${path.module}/web/driftwood.conf.tftpl", {
      hostname = "${var.prefix}-web${count.index}"
      snips    = join(" ", local.private_ip)
    })
  }))

  os_disk {
    name                 = "${var.prefix}-web${count.index}-osdisk"
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "minimal"
    version   = "latest"
  }

  boot_diagnostics {}

  depends_on = [
    azurerm_subnet_network_security_group_association.private,
    azurerm_subnet_nat_gateway_association.private,
  ]

  lifecycle {
    # Content updates go through driftwood-sync, not a rebuild.
    ignore_changes = [source_image_reference, custom_data]
  }
}

resource "azurerm_dev_test_global_vm_shutdown_schedule" "web" {
  count              = var.auto_shutdown_enabled ? local.web_count : 0
  virtual_machine_id = azurerm_linux_virtual_machine.web[count.index].id
  location           = data.azurerm_resource_group.lab.location
  enabled            = true

  daily_recurrence_time = var.auto_shutdown_time
  timezone              = var.auto_shutdown_timezone

  notification_settings {
    enabled = false
  }

  tags = var.tags
}
