#!/usr/bin/env bash
# Print the NSIP of the current HA primary, asking each node through
# NetScaler Console Service (the same proxy path the Terraform provider uses).
#
# Usage: find-ha-primary.sh <nsip> [<nsip> ...]
# Env:   CONSOLE_URL, CONSOLE_CLIENT_ID, CONSOLE_CLIENT_SECRET
set -euo pipefail

: "${CONSOLE_URL:?}" "${CONSOLE_CLIENT_ID:?}" "${CONSOLE_CLIENT_SECRET:?}"
api="${CONSOLE_URL%/}/nitro/v1/config"

login=$(jq -n --arg id "$CONSOLE_CLIENT_ID" --arg secret "$CONSOLE_CLIENT_SECRET" \
  '{login: {ID: $id, Secret: $secret}}')
sessid=$(curl -sS --fail-with-body -X POST "$api/login" \
  -H 'Content-Type: application/json' -d "$login" | jq -r '.login[0].sessionid // empty')
if [ -z "$sessid" ]; then
  echo "Console login failed: check CONSOLE_CLIENT_ID / CONSOLE_CLIENT_SECRET and CONSOLE_URL" >&2
  exit 1
fi

for ip in "$@"; do
  state=$(curl -sS "$api/hanode/0" \
    -H "Cookie: SESSID=$sessid" \
    -H "_MPS_API_PROXY_MANAGED_INSTANCE_IP: $ip" | jq -r '.hanode[0].state // empty' || true)
  echo "$ip: ${state:-no answer (is it managed in Console?)}" >&2
  if [ "$state" = "Primary" ]; then
    echo "$ip"
    exit 0
  fi
done

echo "No HA primary found among: $*" >&2
exit 1
