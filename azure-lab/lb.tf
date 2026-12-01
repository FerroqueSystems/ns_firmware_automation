#############################################
# Azure Standard Load Balancer in front of the HA pair (HA-INC pattern).
# Only the current primary answers the TCP 9000 probe, so the ALB always
# sends traffic to the active node. Floating IP is enabled so packets arrive
# with destination = ALB public IP, which is configured as the VIP on both nodes.
#############################################

resource "azurerm_public_ip" "alb" {
  name                = "${var.prefix}-pip-alb"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_lb" "alb" {
  name                = "${var.prefix}-alb"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  sku                 = "Standard"
  tags                = var.tags

  frontend_ip_configuration {
    name                 = "frontend"
    public_ip_address_id = azurerm_public_ip.alb.id
  }
}

resource "azurerm_lb_backend_address_pool" "adc" {
  name            = "adc-public-nics"
  loadbalancer_id = azurerm_lb.alb.id
}

resource "azurerm_network_interface_backend_address_pool_association" "adc" {
  count                   = 2
  network_interface_id    = azurerm_network_interface.adc_public[count.index].id
  ip_configuration_name   = "public"
  backend_address_pool_id = azurerm_lb_backend_address_pool.adc.id
}

resource "azurerm_lb_probe" "ha" {
  name                = "netscaler-ha-probe"
  loadbalancer_id     = azurerm_lb.alb.id
  protocol            = "Tcp"
  port                = 9000
  interval_in_seconds = 5
  number_of_probes    = 2
}

resource "azurerm_lb_rule" "vip" {
  for_each = toset([for p in var.alb_ports : tostring(p)])

  name                           = "tcp-${each.value}"
  loadbalancer_id                = azurerm_lb.alb.id
  frontend_ip_configuration_name = "frontend"
  protocol                       = "Tcp"
  frontend_port                  = tonumber(each.value)
  backend_port                   = tonumber(each.value)
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.adc.id]
  probe_id                       = azurerm_lb_probe.ha.id
  floating_ip_enabled            = true
  idle_timeout_in_minutes        = 4
  load_distribution              = "Default"
  # Outbound is handled explicitly (NAT gateway on mgmt); don't use the LB for SNAT.
  disable_outbound_snat = true
}
