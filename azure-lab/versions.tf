terraform {
  required_version = ">= 1.9.0" # cross-variable validation

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }

  # State lives in the shared lab state account (created for Driftwood),
  # in this project's own container. Entra ID auth only, no storage keys.
  # Locally: `az login` + Storage Blob Data Contributor on the container.
  # In Actions: OIDC via ARM_USE_OIDC / ARM_CLIENT_ID / ARM_TENANT_ID.
  backend "azurerm" {
    resource_group_name  = "rg-driftwood-tfstate"
    storage_account_name = "driftwoodtfstate"
    container_name       = "ns-firmware-lab"
    key                  = "azure-lab.tfstate"
    use_azuread_auth     = true
  }
}

provider "azurerm" {
  features {}

  # The pipeline identity only has Contributor on the lab resource group,
  # so it can't register resource providers at subscription scope.
  resource_provider_registrations = "none"

  # Falls back to ARM_SUBSCRIPTION_ID / az CLI context when null.
  subscription_id = var.subscription_id
}
