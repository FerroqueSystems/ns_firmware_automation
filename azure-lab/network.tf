# Created by bootstrap/bootstrap.sh (the pipeline identity is scoped to it).
data "azurerm_resource_group" "lab" {
  name = var.resource_group_name
}

resource "azurerm_virtual_network" "lab" {
  name                = "${var.prefix}-vnet"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  address_space       = [var.vnet_address_space]
  tags                = var.tags
}

#############################################
# Subnets
# Default outbound access is disabled everywhere (Azure best practice);
# internet egress is explicit via the NAT gateway on the management subnet.
#############################################

resource "azurerm_subnet" "management" {
  name                            = "${var.prefix}-snet-mgmt"
  resource_group_name             = data.azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = [var.management_subnet_prefix]
  default_outbound_access_enabled = false
}

resource "azurerm_subnet" "public" {
  name                            = "${var.prefix}-snet-public"
  resource_group_name             = data.azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = [var.public_subnet_prefix]
  default_outbound_access_enabled = false
}

resource "azurerm_subnet" "private" {
  name                            = "${var.prefix}-snet-private"
  resource_group_name             = data.azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = [var.private_subnet_prefix]
  default_outbound_access_enabled = false
}

#############################################
# NAT gateway: outbound internet for the management subnet
# (Console agent -> NetScaler Console service, NSIP -> updates/telemetry).
#############################################

resource "azurerm_public_ip" "nat" {
  name                = "${var.prefix}-pip-nat"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_nat_gateway" "lab" {
  name                    = "${var.prefix}-natgw"
  location                = data.azurerm_resource_group.lab.location
  resource_group_name     = data.azurerm_resource_group.lab.name
  sku_name                = "Standard"
  idle_timeout_in_minutes = 4
  tags                    = var.tags
}

resource "azurerm_nat_gateway_public_ip_association" "lab" {
  nat_gateway_id       = azurerm_nat_gateway.lab.id
  public_ip_address_id = azurerm_public_ip.nat.id
}

resource "azurerm_subnet_nat_gateway_association" "management" {
  subnet_id      = azurerm_subnet.management.id
  nat_gateway_id = azurerm_nat_gateway.lab.id
}

#############################################
# NSGs
# Intra-VNet traffic (HA heartbeats/sync, agent <-> NSIP, bastion -> NSIP)
# and Azure LB health probes are allowed by the default
# AllowVnetInBound / AllowAzureLoadBalancerInBound rules.
# Everything else inbound from the internet is denied by default.
#############################################

# Management: only the bastion is reachable from outside, and only from your IP.
resource "azurerm_network_security_group" "management" {
  name                = "${var.prefix}-nsg-mgmt"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  security_rule {
    name                       = "allow-ssh-to-bastion-from-admin"
    priority                   = 1000
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefixes    = var.controlling_cidrs
    destination_address_prefix = local.bastion_ip
  }

  dynamic "security_rule" {
    for_each = var.nsip_public_ip_enabled ? [1] : []
    content {
      name                         = "allow-admin-to-nsips-from-admin"
      priority                     = 1010
      direction                    = "Inbound"
      access                       = "Allow"
      protocol                     = "Tcp"
      source_port_range            = "*"
      destination_port_ranges      = ["22", "443"]
      source_address_prefixes      = var.controlling_cidrs
      destination_address_prefixes = local.nsip
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "management" {
  subnet_id                 = azurerm_subnet.management.id
  network_security_group_id = azurerm_network_security_group.management.id
}

# Public (client/VIP): HTTP/HTTPS via the Azure LB, from your IP only.
resource "azurerm_network_security_group" "public" {
  name                = "${var.prefix}-nsg-public"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  security_rule {
    name                       = "allow-web-from-admin"
    priority                   = 1000
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = [for p in var.alb_ports : tostring(p)]
    source_address_prefixes    = var.controlling_cidrs
    destination_address_prefix = "*"
  }

  # The demo desktop (desktop.tf) reaches the VIP as an outside client.
  dynamic "security_rule" {
    for_each = var.deploy_demo_desktop ? [1] : []
    content {
      name                       = "allow-web-from-demo-desktop"
      priority                   = 1010
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = [for p in var.alb_ports : tostring(p)]
      source_address_prefix      = azurerm_public_ip.desktop[0].ip_address
      destination_address_prefix = "*"
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "public" {
  subnet_id                 = azurerm_subnet.public.id
  network_security_group_id = azurerm_network_security_group.public.id
}

# Private (server/SNIP): VNet-internal only (defaults). The web servers are
# narrower still: HTTP from the NetScaler SNIPs and SSH from the bastion.
resource "azurerm_network_security_group" "private" {
  name                = "${var.prefix}-nsg-private"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  tags                = var.tags

  dynamic "security_rule" {
    for_each = var.deploy_web_servers ? [1] : []
    content {
      name                         = "allow-http-to-web-from-snips"
      priority                     = 1000
      direction                    = "Inbound"
      access                       = "Allow"
      protocol                     = "Tcp"
      source_port_range            = "*"
      destination_port_range       = "80"
      source_address_prefixes      = local.private_ip
      destination_address_prefixes = local.web_ip
    }
  }

  dynamic "security_rule" {
    for_each = var.deploy_web_servers ? [1] : []
    content {
      name                         = "allow-ssh-to-web-from-bastion"
      priority                     = 1010
      direction                    = "Inbound"
      access                       = "Allow"
      protocol                     = "Tcp"
      source_port_range            = "*"
      destination_port_range       = "22"
      source_address_prefix        = local.bastion_ip
      destination_address_prefixes = local.web_ip
    }
  }

  dynamic "security_rule" {
    for_each = var.deploy_web_servers ? [1] : []
    content {
      name                         = "deny-other-vnet-to-web"
      priority                     = 4000
      direction                    = "Inbound"
      access                       = "Deny"
      protocol                     = "*"
      source_port_range            = "*"
      destination_port_range       = "*"
      source_address_prefix        = "VirtualNetwork"
      destination_address_prefixes = local.web_ip
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "private" {
  subnet_id                 = azurerm_subnet.private.id
  network_security_group_id = azurerm_network_security_group.private.id
}
