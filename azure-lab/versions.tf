terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {
    resource_group {
      # Lab teardown: allow destroying the RG even if something was added by hand.
      prevent_deletion_if_contains_resources = false
    }
  }

  # Falls back to ARM_SUBSCRIPTION_ID / az CLI context when null.
  subscription_id = var.subscription_id
}
