#!/usr/bin/env bash
# One-time setup for the azure-lab pipeline. Run by a person with Owner on the
# subscription, `az login` done, and `gh auth login` done. Safe to re-run.
#
# Reuses the lab subscription and the shared driftwoodtfstate state account.
#
# Creates:
#   Azure  - rg-nsfw-lab (Canada Central)
#          - "ns-firmware-lab" container in the driftwoodtfstate account
#          - Entra app + service principal "github-ns-firmware-automation"
#            with GitHub OIDC federated credentials (no client secret)
#          - Contributor on rg-nsfw-lab only
#          - Storage Blob Data Contributor on the "ns-firmware-lab" container only
#   GitHub - AZURE_CLIENT_ID / AZURE_TENANT_ID / AZURE_SUBSCRIPTION_ID variables
#          - "azure-lab" environment: required reviewer, main branch only
#
# Prerequisite (once per subscription, already done):
#   az vm image terms accept --publisher citrix --offer netscalervpx-141 --plan netscaler_141_byol_private
#   az vm image terms accept --publisher citrix --offer netscaler_console_agent --plan netscaler_agent_service
set -euo pipefail

REPO="FerroqueSystems/ns_firmware_automation"
RG="rg-nsfw-lab"
LOCATION="canadacentral"
STATE_RG="rg-driftwood-tfstate"
STATE_ACCOUNT="driftwoodtfstate"
STATE_CONTAINER="ns-firmware-lab"
APP_NAME="github-ns-firmware-automation"
ENVIRONMENT="azure-lab"
REVIEWER="${REVIEWER:-rjfaulknerjr}"   # GitHub login that approves apply/destroy

SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
echo "Subscription: $(az account show --query name -o tsv) ($SUB_ID)"

# GitHub OIDC subject prefix. This org uses immutable subjects
# (repo:Owner@id/repo@id), so read the prefix instead of guessing it.
SUB_PREFIX=$(gh api "repos/$REPO/actions/oidc/customization/sub" -q '.sub_claim_prefix // empty')
[ -n "$SUB_PREFIX" ] || SUB_PREFIX="repo:$REPO"
echo "OIDC subject prefix: $SUB_PREFIX"

echo "== Resource group"
az group create -n "$RG" -l "$LOCATION" \
  --tags project=ns-firmware-automation purpose=netscaler-firmware-upgrade-testing managed-by=bootstrap repo="$REPO" -o none

echo "== State container"
az storage container create --account-name "$STATE_ACCOUNT" -n "$STATE_CONTAINER" \
  --auth-mode key --only-show-errors -o none
STATE_ACCOUNT_ID=$(az storage account show -g "$STATE_RG" -n "$STATE_ACCOUNT" --query id -o tsv)
CONTAINER_SCOPE="$STATE_ACCOUNT_ID/blobServices/default/containers/$STATE_CONTAINER"

echo "== App registration"
APP_ID=$(az ad app list --display-name "$APP_NAME" --query "[0].appId" -o tsv)
if [ -z "$APP_ID" ]; then
  APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)
fi
az ad sp show --id "$APP_ID" -o none 2>/dev/null || az ad sp create --id "$APP_ID" -o none
SP_OBJ=$(az ad sp show --id "$APP_ID" --query id -o tsv)
echo "appId=$APP_ID"

add_fic() { # name subject description
  if az ad app federated-credential show --id "$APP_ID" --federated-credential-id "$1" -o none 2>/dev/null; then
    echo "  federated credential $1 exists"
  else
    az ad app federated-credential create --id "$APP_ID" -o none --parameters "$(cat <<JSON
{"name":"$1","issuer":"https://token.actions.githubusercontent.com","subject":"$2","audiences":["api://AzureADTokenExchange"],"description":"$3"}
JSON
)"
    echo "  added $1 -> $2"
  fi
}
echo "== Federated credentials"
add_fic "$ENVIRONMENT" "$SUB_PREFIX:environment:$ENVIRONMENT" "Gated terraform apply/destroy"
add_fic main-branch    "$SUB_PREFIX:ref:refs/heads/main"      "Terraform plan on push to main"
add_fic pull-request   "$SUB_PREFIX:pull_request"             "Terraform plan on PRs (same-repo only; forks get no token)"

echo "== Role assignments"
assign() { # role scope
  if [ -z "$(az role assignment list --assignee "$SP_OBJ" --role "$1" --scope "$2" --query '[0].id' -o tsv)" ]; then
    az role assignment create --assignee-object-id "$SP_OBJ" --assignee-principal-type ServicePrincipal \
      --role "$1" --scope "$2" -o none
    echo "  $1 on $2"
  else
    echo "  $1 already on $2"
  fi
}
assign "Contributor" "$(az group show -n "$RG" --query id -o tsv)"
assign "Storage Blob Data Contributor" "$CONTAINER_SCOPE"

echo "== GitHub variables"
gh variable set AZURE_CLIENT_ID       -R "$REPO" -b "$APP_ID"
gh variable set AZURE_TENANT_ID       -R "$REPO" -b "$TENANT_ID"
gh variable set AZURE_SUBSCRIPTION_ID -R "$REPO" -b "$SUB_ID"

echo "== GitHub $ENVIRONMENT environment"
REVIEWER_ID=$(gh api "users/$REVIEWER" -q .id)
gh api -X PUT "repos/$REPO/environments/$ENVIRONMENT" --input - >/dev/null <<JSON
{
  "reviewers": [{"type": "User", "id": $REVIEWER_ID}],
  "prevent_self_review": false,
  "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}
}
JSON
if ! gh api "repos/$REPO/environments/$ENVIRONMENT/deployment-branch-policies" -q '.branch_policies[].name' | grep -qx main; then
  gh api -X POST "repos/$REPO/environments/$ENVIRONMENT/deployment-branch-policies" \
    -f name=main -f type=branch >/dev/null
fi
echo "  $ENVIRONMENT: reviewer $REVIEWER, deploys from main only"

echo "Done."
