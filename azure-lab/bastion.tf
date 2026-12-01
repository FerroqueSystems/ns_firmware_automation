#############################################
# Ubuntu bastion / jump host in the management subnet.
# SSH from controlling_cidrs only; reach NSIP GUIs with an SSH tunnel, e.g.
#   ssh -L 8443:10.20.1.10:443 -L 8444:10.20.1.11:443 <user>@<bastion_public_ip>
#############################################

resource "azurerm_public_ip" "bastion" {
  name                = "${var.prefix}-pip-bastion"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_network_interface" "bastion" {
  name                = "${var.prefix}-nic-bastion"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  ip_configuration {
    name                          = "management"
    subnet_id                     = azurerm_subnet.management.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.bastion_ip
    public_ip_address_id          = azurerm_public_ip.bastion.id
  }
}

resource "azurerm_linux_virtual_machine" "bastion" {
  name                = "${var.prefix}-bastion"
  computer_name       = "${var.prefix}-bastion"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  size                = var.bastion_vm_size
  tags                = var.tags

  admin_username                  = var.bastion_admin_username
  disable_password_authentication = true

  dynamic "admin_ssh_key" {
    for_each = toset([for k in var.ssh_public_keys : trimspace(k)])
    content {
      username   = var.bastion_admin_username
      public_key = admin_ssh_key.value
    }
  }

  network_interface_ids = [azurerm_network_interface.bastion.id]

  custom_data = base64encode(<<-EOT
    #cloud-config
    package_update: true
    packages: [curl, jq, python3-pip, python3-venv, sshpass, nmap, unzip]
  EOT
  )

  os_disk {
    name                 = "${var.prefix}-bastion-osdisk"
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  boot_diagnostics {}

  depends_on = [
    azurerm_subnet_network_security_group_association.management,
    azurerm_subnet_nat_gateway_association.management,
  ]

  lifecycle {
    ignore_changes = [source_image_reference, custom_data]
  }
}
