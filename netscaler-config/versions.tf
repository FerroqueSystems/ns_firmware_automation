terraform {
  required_version = ">= 1.5.0"

  required_providers {
    citrixadc = {
      source  = "citrix/citrixadc"
      version = "~> 3.0"
    }
  }

  # Same lab state account as azure-lab, separate state file.
  backend "azurerm" {
    resource_group_name  = "rg-driftwood-tfstate"
    storage_account_name = "driftwoodtfstate"
    container_name       = "ns-firmware-lab"
    key                  = "netscaler-config.tfstate"
    use_azuread_auth     = true
  }
}

# NITRO calls go through NetScaler Console Service: the provider logs in to
# Console with an API client, and Console relays each call to the NetScaler
# named in proxied_ns through the lab's Console agent. The NSIPs stay private
# and the pipeline needs no network path to them.
#
# proxied_ns must be the current HA primary (config made on the primary is
# propagated to the secondary). The workflow looks it up before planning.
provider "citrixadc" {
  endpoint   = var.console_url
  username   = var.console_client_id
  password   = var.console_client_secret
  proxied_ns = var.ns_primary_ip
  is_cloud   = true
  do_login   = true
}
