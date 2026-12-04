variable "console_url" {
  description = "NetScaler Console Service API endpoint for your region (US: https://adm.cloud.com)."
  type        = string
  default     = "https://adm.cloud.com"
}

variable "console_client_id" {
  description = "Citrix Cloud API client ID with access to NetScaler Console."
  type        = string
}

variable "console_client_secret" {
  description = "Secret for console_client_id."
  type        = string
  sensitive   = true
}

variable "ns_primary_ip" {
  description = "NSIP of the current HA primary, as managed in Console. The workflow finds it; locally, check `show ha node`."
  type        = string

  validation {
    condition     = can(cidrhost("${var.ns_primary_ip}/32", 0))
    error_message = "ns_primary_ip must be an IPv4 address."
  }
}

variable "lab_state" {
  description = "Where the azure-lab state lives (for the VIP and web server addresses)."
  type = object({
    resource_group_name  = string
    storage_account_name = string
    container_name       = string
    key                  = string
  })
  default = {
    resource_group_name  = "rg-driftwood-tfstate"
    storage_account_name = "driftwoodtfstate"
    container_name       = "ns-firmware-lab"
    key                  = "azure-lab.tfstate"
  }
}

variable "iprep_demo_block_ips" {
  description = "Extra client IPv4 addresses for the IP reputation policy to drop, to show a live drop in the demo. Leave empty normally."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for ip in var.iprep_demo_block_ips : can(cidrhost("${ip}/32", 0))])
    error_message = "iprep_demo_block_ips must contain IPv4 addresses."
  }
}

variable "geo_block_demo_desktop" {
  description = "Put the lab's demo desktop (azure-lab output demo_desktop_public_ip) in the geo blocklist. Set false to unblock it after the demo."
  type        = bool
  default     = true
}

variable "geo_blocklist_ips" {
  description = "Other client IPv4 addresses for the geo blocklist. Single addresses only: the policy matches exact text."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for ip in var.geo_blocklist_ips : can(cidrhost("${ip}/32", 0))])
    error_message = "geo_blocklist_ips must contain single IPv4 addresses (no ranges or CIDRs)."
  }
}
