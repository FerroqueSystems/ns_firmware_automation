locals {
  # Static IPs so each node's pre-boot config can reference its peer
  # deterministically and addresses survive rebuilds.
  nsip       = [cidrhost(var.management_subnet_prefix, 10), cidrhost(var.management_subnet_prefix, 11)]
  public_ip  = [cidrhost(var.public_subnet_prefix, 10), cidrhost(var.public_subnet_prefix, 11)]
  private_ip = [cidrhost(var.private_subnet_prefix, 10), cidrhost(var.private_subnet_prefix, 11)]
  agent_ip   = cidrhost(var.management_subnet_prefix, 20)
  bastion_ip = cidrhost(var.management_subnet_prefix, 30)

  public_mask  = cidrnetmask(var.public_subnet_prefix)
  private_mask = cidrnetmask(var.private_subnet_prefix)

  # HA-INC (required across Azure zones). Each node owns its own SNIPs;
  # the ALB frontend IP is the shared VIP.
  adc_preboot = [for i in [0, 1] : <<-EOT
    <NS-PRE-BOOT-CONFIG>
      <NS-CONFIG>
        set systemparameter -promptString "%u@%s"
        add ip ${azurerm_public_ip.alb.ip_address} ${local.public_mask} -type VIP
        add ip ${local.public_ip[i]} ${local.public_mask} -type SNIP
        add ip ${local.private_ip[i]} ${local.private_mask} -type SNIP
        add ha node 1 ${local.nsip[1 - i]} -inc ENABLED
        set ns rpcNode ${local.nsip[0]} -password ${var.rpc_node_password} -secure YES
        set ns rpcNode ${local.nsip[1]} -password ${var.rpc_node_password} -secure YES
      </NS-CONFIG>
    </NS-PRE-BOOT-CONFIG>
  EOT
  ]
}

# Optional: direct public access to the NSIPs (off by default; use the bastion).
resource "azurerm_public_ip" "nsip" {
  count               = var.nsip_public_ip_enabled ? 2 : 0
  name                = "${var.prefix}-pip-nsip-${count.index}"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = [var.adc_zones[count.index]]
  tags                = var.tags
}

resource "azurerm_network_interface" "adc_mgmt" {
  count               = 2
  name                = "${var.prefix}-nic-vpx${count.index}-mgmt"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  ip_configuration {
    name                          = "management"
    subnet_id                     = azurerm_subnet.management.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.nsip[count.index]
    public_ip_address_id          = try(azurerm_public_ip.nsip[count.index].id, null)
  }
}

resource "azurerm_network_interface" "adc_public" {
  count               = 2
  name                = "${var.prefix}-nic-vpx${count.index}-public"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  ip_configuration {
    name                          = "public"
    subnet_id                     = azurerm_subnet.public.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.public_ip[count.index]
  }
}

resource "azurerm_network_interface" "adc_private" {
  count               = 2
  name                = "${var.prefix}-nic-vpx${count.index}-private"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  ip_configuration {
    name                          = "private"
    subnet_id                     = azurerm_subnet.private.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.private_ip[count.index]
  }
}

locals {
  adc_nic_ids = [for i in [0, 1] : [
    azurerm_network_interface.adc_mgmt[i].id, # first NIC = management (NSIP)
    azurerm_network_interface.adc_public[i].id,
    azurerm_network_interface.adc_private[i].id,
  ]]
}

# Node 0 is created first so it comes up as the initial primary.
# deploy_netscalers = false skips both VPX VMs (e.g. while the Marketplace
# image isn't available) but keeps their NICs, LB pool and the rest of the lab.
module "vpx0" {
  source = "./modules/vpx"
  count  = var.deploy_netscalers ? 1 : 0

  name                  = "${var.prefix}-vpx0"
  location              = data.azurerm_resource_group.lab.location
  resource_group_name   = data.azurerm_resource_group.lab.name
  zone                  = var.adc_zones[0]
  size                  = var.adc_vm_size
  tags                  = merge(var.tags, { ha_node = "0" })
  admin_username        = var.adc_admin_username
  admin_password        = var.adc_admin_password
  ssh_public_keys       = var.ssh_public_keys
  custom_data           = local.adc_preboot[0]
  network_interface_ids = local.adc_nic_ids[0]
  image_offer           = var.vpx_image_offer
  image_sku             = var.vpx_image_sku
  image_version         = var.vpx_image_version

  auto_shutdown_enabled  = var.auto_shutdown_enabled
  auto_shutdown_time     = var.auto_shutdown_time
  auto_shutdown_timezone = var.auto_shutdown_timezone

  depends_on = [
    azurerm_subnet_network_security_group_association.management,
    azurerm_subnet_network_security_group_association.public,
    azurerm_subnet_network_security_group_association.private,
    azurerm_subnet_nat_gateway_association.management,
    azurerm_network_interface_backend_address_pool_association.adc,
  ]
}

# Node 1 joins afterwards as the secondary.
module "vpx1" {
  source = "./modules/vpx"
  count  = var.deploy_netscalers ? 1 : 0

  name                  = "${var.prefix}-vpx1"
  location              = data.azurerm_resource_group.lab.location
  resource_group_name   = data.azurerm_resource_group.lab.name
  zone                  = var.adc_zones[1]
  size                  = var.adc_vm_size
  tags                  = merge(var.tags, { ha_node = "1" })
  admin_username        = var.adc_admin_username
  admin_password        = var.adc_admin_password
  ssh_public_keys       = var.ssh_public_keys
  custom_data           = local.adc_preboot[1]
  network_interface_ids = local.adc_nic_ids[1]
  image_offer           = var.vpx_image_offer
  image_sku             = var.vpx_image_sku
  image_version         = var.vpx_image_version

  auto_shutdown_enabled  = var.auto_shutdown_enabled
  auto_shutdown_time     = var.auto_shutdown_time
  auto_shutdown_timezone = var.auto_shutdown_timezone

  depends_on = [module.vpx0]
}
