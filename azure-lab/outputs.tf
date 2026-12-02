output "alb_public_ip" {
  description = "Azure LB frontend / NetScaler VIP. Reachable on alb_ports from controlling_cidrs only."
  value       = azurerm_public_ip.alb.ip_address
}

output "bastion_public_ip" {
  value = azurerm_public_ip.bastion.ip_address
}

output "bastion_ssh" {
  description = "SSH to the bastion with tunnels to both NetScaler GUIs (https://localhost:8443 and :8444)."
  value       = "ssh -L 8443:${local.nsip[0]}:443 -L 8444:${local.nsip[1]}:443 ${var.bastion_admin_username}@${azurerm_public_ip.bastion.ip_address}"
}

output "nsip_private" {
  description = "Private NSIPs [vpx0 (initial primary), vpx1 (initial secondary)]. Use these when adding the instances in Console."
  value       = local.nsip
}

output "nsip_public" {
  description = "Only populated when nsip_public_ip_enabled = true."
  value       = azurerm_public_ip.nsip[*].ip_address
}

output "snip_public_subnet" {
  value = local.public_ip
}

output "snip_private_subnet" {
  value = local.private_ip
}

output "agent_private_ip" {
  value = var.deploy_agent ? local.agent_ip : null
}

output "nat_egress_ip" {
  description = "Outbound public IP for the management subnet (allow-list this at Console/licensing if needed)."
  value       = azurerm_public_ip.nat.ip_address
}

output "vm_ids" {
  description = "All lab VM IDs (for az vm start/deallocate --ids)."
  value       = local.lab_vm_ids
}

output "web_private_ips" {
  description = "Backend web servers [web0 (zone 1), web1 (zone 2)]. SSH to them from the bastion."
  value       = var.deploy_web_servers ? local.web_ip : []
}

output "netscaler_lb_config" {
  description = "NetScaler CLI for the Driftwood LB vserver on the VIP. Paste it on the primary."
  value = var.deploy_web_servers ? templatefile("${path.module}/netscaler/driftwood-lb.conf.tftpl", {
    web_ip = local.web_ip
    vip    = azurerm_public_ip.alb.ip_address
  }) : null
}
