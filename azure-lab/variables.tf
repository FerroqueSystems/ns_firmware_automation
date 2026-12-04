#############################################
# General
#############################################

variable "subscription_id" {
  description = "Azure subscription ID. Leave null to use ARM_SUBSCRIPTION_ID or the current az CLI context."
  type        = string
  default     = null
}

variable "resource_group_name" {
  description = "Existing resource group for the lab (created by bootstrap/bootstrap.sh)."
  type        = string
  default     = "rg-nsfw-lab"
}

variable "prefix" {
  description = "Name prefix for all resources."
  type        = string
  default     = "nsfw-lab"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    purpose = "netscaler-firmware-upgrade-testing"
  }
}

#############################################
# Network
#############################################

variable "vnet_address_space" {
  description = "VNet CIDR."
  type        = string
  default     = "10.20.0.0/16"
}

variable "management_subnet_prefix" {
  description = "Management subnet (NSIPs + Console agent)."
  type        = string
  default     = "10.20.1.0/24"
}

variable "public_subnet_prefix" {
  description = "Public/client subnet (VIP via Azure LB + client-side SNIP)."
  type        = string
  default     = "10.20.2.0/24"
}

variable "private_subnet_prefix" {
  description = "Private/server subnet (server-side SNIP, backend servers)."
  type        = string
  default     = "10.20.3.0/24"
}

variable "controlling_cidrs" {
  description = "Your public IP(s) as CIDR (e.g. [\"203.0.113.10/32\"]). The only sources allowed to SSH to the bastion and reach the ALB VIP."
  type        = list(string)

  validation {
    condition     = length(var.controlling_cidrs) > 0 && !contains(var.controlling_cidrs, "0.0.0.0/0")
    error_message = "controlling_cidrs must be set and must not be 0.0.0.0/0."
  }
}

variable "alb_ports" {
  description = "TCP ports load-balanced by the Azure LB to the NetScaler VIP (also opened in the public NSG to controlling_cidrs)."
  type        = list(number)
  default     = [80, 443]
}

variable "nsip_public_ip_enabled" {
  description = "Attach public IPs to the NSIPs (restricted to controlling_cidrs). Off by default: production pattern is NSIP access via the bastion."
  type        = bool
  default     = false
}

#############################################
# Bastion
#############################################

variable "bastion_vm_size" {
  description = "Ubuntu bastion size. D-series: B-series capacity is unreliable in canadacentral and A-series isn't offered to this subscription. Gen2 required (Ubuntu 24.04 'server' image)."
  type        = string
  default     = "Standard_D2als_v6"
}

variable "bastion_admin_username" {
  type    = string
  default = "azureuser"
}

variable "ssh_public_keys" {
  description = <<-EOT
    SSH public keys (key contents, not file paths) installed on every VM:
    bastion, both VPX nodes (for the ADC admin user) and the Console agent.
    From GitHub Actions: TF_VAR_ssh_public_keys='["ssh-ed25519 AAAA... user1","ssh-rsa AAAA... user2"]'
  EOT
  type        = list(string)

  validation {
    condition     = length(var.ssh_public_keys) > 0 && alltrue([for k in var.ssh_public_keys : can(regex("^(ssh-(rsa|ed25519)|ecdsa-sha2-nistp(256|384|521)) ", trimspace(k)))])
    error_message = "Provide at least one OpenSSH public key (ssh-rsa, ssh-ed25519 or ecdsa-sha2-*)."
  }
}

#############################################
# NetScaler VPX HA pair
#############################################

variable "deploy_netscalers" {
  description = "Create the two VPX VMs. Set false to deploy the rest of the lab while the VPX Marketplace image is unavailable."
  type        = bool
  default     = true
}

variable "adc_admin_username" {
  description = "NetScaler admin user."
  type        = string
  default     = "nsroot"
}

variable "adc_admin_password" {
  description = "NetScaler admin password (Azure complexity rules apply)."
  type        = string
  sensitive   = true
}

variable "rpc_node_password" {
  description = "RPC node password set on both HA nodes."
  type        = string
  sensitive   = true
}

variable "adc_vm_size" {
  description = "VPX VM size. Must allow 3 NICs and be zonal. D8s_v5 (4 NICs) is the cheapest NetScaler-documented size that fits in canadacentral."
  type        = string
  default     = "Standard_D8s_v5"
}

variable "adc_zones" {
  description = "Availability zones for node 0 (initial primary) and node 1 (initial secondary)."
  type        = list(string)
  default     = ["1", "2"]

  validation {
    condition     = length(var.adc_zones) == 2 && var.adc_zones[0] != var.adc_zones[1]
    error_message = "Provide exactly two different zones."
  }
}

# NetScaler VPX private plans (Citrix Marketplace, BYOL). Each plan is only
# visible to subscriptions Citrix has added to its private audience, and its
# terms must be accepted once per subscription. The FIPS plans live under
# differently named offers:
#
#   offer              plan (SKU)
#   netscalervpx-141   netscaler_141_byol_private
#   netscalervpx-131   netscaler_131_byol_private
#   adcvpxfips-14-1    netscaler_141_fips_byol_private
#   adcvpxfips-13-1    netscaler_131_fips_byol_private

variable "vpx_image_offer" {
  description = "Citrix Marketplace offer for the VPX private plan (see the table above)."
  type        = string
  default     = "netscalervpx-141"
}

variable "vpx_image_sku" {
  description = "VPX private plan ID. BYOL: no Citrix software meter; licence is applied via Console/pooled licensing (or runs unlicensed for lab)."
  type        = string
  default     = "netscaler_141_byol_private"

  validation {
    condition = contains([
      "netscalervpx-141/netscaler_141_byol_private",
      "netscalervpx-131/netscaler_131_byol_private",
      "adcvpxfips-14-1/netscaler_141_fips_byol_private",
      "adcvpxfips-13-1/netscaler_131_fips_byol_private",
    ], "${var.vpx_image_offer}/${var.vpx_image_sku}")
    error_message = "vpx_image_offer / vpx_image_sku must be one of the Citrix private plan pairs listed in variables.tf (FIPS plans use the adcvpxfips-* offers)."
  }
}

variable "vpx_image_version" {
  description = "VPX build to deploy. Deliberately older than the upgrade target (141.73.058) so there is something to upgrade."
  type        = string
  default     = "141.73.49"
}

#############################################
# Backend web servers (Driftwood Ale Works on Apache)
#############################################

variable "deploy_web_servers" {
  description = "Create the two Ubuntu/Apache backend VMs in snet-private (10.20.3.20 and .21)."
  type        = bool
  default     = true
}

variable "web_vm_size" {
  description = "Web server size. D2als_v6 for the same reasons as the bastion (B-series capacity, no A-series)."
  type        = string
  default     = "Standard_D2als_v6"
}

variable "web_content_repo" {
  description = "Public Git repo the web servers pull azure-lab/web/site from at first boot."
  type        = string
  default     = "https://github.com/FerroqueSystems/ns_firmware_automation.git"
}

variable "web_content_ref" {
  description = "Branch or tag of web_content_repo to publish."
  type        = string
  default     = "main"
}

#############################################
# NetScaler Console agent
#############################################

variable "deploy_agent" {
  description = "Deploy the NetScaler Console (service) agent VM."
  type        = bool
  default     = true
}

variable "agent_vm_size" {
  description = "Agent VM size (4 vCPU / 16 GB, production sizing)."
  type        = string
  default     = "Standard_D4s_v3"
}

variable "agent_image_version" {
  description = "netscaler_console_agent / netscaler_agent_service image version."
  type        = string
  default     = "latest"
}

variable "agent_admin_username" {
  description = "Agent admin user. Must not be 'nsroot' or 'admin'."
  type        = string
  default     = "agentadmin"

  validation {
    condition     = !contains(["nsroot", "admin"], lower(var.agent_admin_username))
    error_message = "The agent username cannot be nsroot or admin."
  }
}

variable "agent_admin_password" {
  description = "Agent admin password (12-72 chars, upper, lower, number, special)."
  type        = string
  sensitive   = true
  default     = null
}

variable "agent_service_url" {
  description = "Service URL from Console > Infrastructure > Agents > Set up agent (e.g. xxxx.agent.adm.cloud.com)."
  type        = string
  default     = null
}

variable "agent_activation_code" {
  description = "Activation code from the same Console 'Set up agent' wizard."
  type        = string
  sensitive   = true
  default     = null
}

#############################################
# Cost control
#############################################

variable "auto_shutdown_enabled" {
  description = "Power off (deallocate) every lab VM daily at auto_shutdown_time."
  type        = bool
  default     = true
}

variable "auto_shutdown_time" {
  description = "Daily shutdown time, HHmm, in auto_shutdown_timezone (DST-aware)."
  type        = string
  default     = "1800"
}

variable "auto_shutdown_timezone" {
  description = "Windows timezone ID for the shutdown schedule."
  type        = string
  default     = "Eastern Standard Time"
}

#############################################
# Demo desktop (desktop.tf)
#############################################

variable "deploy_demo_desktop" {
  description = "Deploy the Windows demo desktop, an outside client for the geo blocklist demo."
  type        = bool
  default     = true
}

variable "desktop_vm_size" {
  description = "Demo desktop size. Gen2 and NVMe (the Windows Server 2025 Datacenter g2 image supports both)."
  type        = string
  default     = "Standard_D2als_v6"
}

variable "desktop_vnet_address_space" {
  description = "Address space of the desktop's own VNet (not peered with the lab)."
  type        = string
  default     = "10.30.0.0/24"
}

variable "desktop_admin_username" {
  description = "Local administrator on the demo desktop (RDP)."
  type        = string
  default     = "demoadmin"
}

variable "desktop_admin_password" {
  description = "Password for desktop_admin_username (Windows complexity rules, 12+ characters)."
  type        = string
  default     = null
  sensitive   = true

  validation {
    condition     = !var.deploy_demo_desktop || length(var.desktop_admin_password == null ? "" : var.desktop_admin_password) >= 12
    error_message = "Set desktop_admin_password (12+ characters, secret DESKTOP_ADMIN_PASSWORD) or set deploy_demo_desktop = false."
  }
}
