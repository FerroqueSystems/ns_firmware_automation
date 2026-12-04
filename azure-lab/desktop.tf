#############################################
# Demo "remote user" desktop: Windows Server 2025 Datacenter (desktop experience, Edge)
# in its own VNet with its own public IP, so its traffic reaches the
# NetScaler VIP from the internet like any outside client's.
#
# The geo blocklist demo adds this public IP to the NetScaler dataset:
# the site loads from the desktop before, and is blocked after.
#
# RDP from controlling_cidrs only. Its IP is also allowed to the VIP
# (public NSG, rule allow-web-from-demo-desktop).
#############################################

locals {
  desktop_count = var.deploy_demo_desktop ? 1 : 0
}

resource "azurerm_virtual_network" "desktop" {
  count               = local.desktop_count
  name                = "${var.prefix}-vnet-desktop"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  address_space       = [var.desktop_vnet_address_space]
  tags                = var.tags
}

# Not peered with the lab VNet: the desktop is an outside client.
resource "azurerm_subnet" "desktop" {
  count                           = local.desktop_count
  name                            = "${var.prefix}-snet-desktop"
  resource_group_name             = data.azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.desktop[0].name
  address_prefixes                = [var.desktop_vnet_address_space]
  default_outbound_access_enabled = false # egress via the VM's own public IP
}

resource "azurerm_network_security_group" "desktop" {
  count               = local.desktop_count
  name                = "${var.prefix}-nsg-desktop"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  security_rule {
    name                       = "allow-rdp-from-admin"
    priority                   = 1000
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "3389"
    source_address_prefixes    = var.controlling_cidrs
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "desktop" {
  count                     = local.desktop_count
  subnet_id                 = azurerm_subnet.desktop[0].id
  network_security_group_id = azurerm_network_security_group.desktop[0].id
}

resource "azurerm_public_ip" "desktop" {
  count               = local.desktop_count
  name                = "${var.prefix}-pip-desktop"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_network_interface" "desktop" {
  count               = local.desktop_count
  name                = "${var.prefix}-nic-desktop"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  ip_configuration {
    name                          = "desktop"
    subnet_id                     = azurerm_subnet.desktop[0].id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.desktop[0].id
  }
}

resource "azurerm_windows_virtual_machine" "desktop" {
  count               = local.desktop_count
  name                = "${var.prefix}-desktop"
  computer_name       = "nsfw-desktop" # 15-character limit
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  size                = var.desktop_vm_size
  tags                = var.tags

  admin_username = var.desktop_admin_username
  admin_password = var.desktop_admin_password

  network_interface_ids = [azurerm_network_interface.desktop[0].id]

  # D*als_v6 sizes only offer NVMe; the image supports it.
  disk_controller_type = "NVMe"
  secure_boot_enabled  = true
  vtpm_enabled         = true

  # No automatic updates or platform patching: a reboot mid-webinar would be
  # worse than a few weeks without patches on a box only RDP-reachable from
  # controlling_cidrs. (Azure Edition images were avoided for this reason:
  # they force AutomaticByPlatform patching.)
  patch_mode                = "Manual"
  automatic_updates_enabled = false

  os_disk {
    name                 = "${var.prefix}-desktop-osdisk"
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "MicrosoftWindowsServer"
    offer     = "WindowsServer"
    sku       = "2025-datacenter-g2"
    version   = "latest"
  }

  boot_diagnostics {}

  depends_on = [azurerm_subnet_network_security_group_association.desktop]

  lifecycle {
    ignore_changes = [source_image_reference]
  }
}

resource "azurerm_dev_test_global_vm_shutdown_schedule" "desktop" {
  count              = var.auto_shutdown_enabled ? local.desktop_count : 0
  virtual_machine_id = azurerm_windows_virtual_machine.desktop[0].id
  location           = data.azurerm_resource_group.lab.location
  enabled            = true

  daily_recurrence_time = var.auto_shutdown_time
  timezone              = var.auto_shutdown_timezone

  notification_settings {
    enabled = false
  }

  tags = var.tags
}
