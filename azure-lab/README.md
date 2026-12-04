# Azure lab: NetScaler VPX HA pair (multi-zone) + Console agent

A production-pattern NetScaler HA deployment in Azure, used to test and demo NetScaler Console firmware
upgrade automation. Adapted from
[netscaler-terraform-modules/azure/deployments/ha_availability_zones](https://github.com/netscaler/netscaler-terraform-modules/tree/master/azure/deployments/ha_availability_zones)
and `deploy_adm_agent_on_existing_vnet`, and updated to current azurerm (v4) and Azure networking practice.

## Architecture

```text
                     Your public IP (controlling_cidrs) ── only allowed source
                         │ 80/443                    │ 22
                         ▼                           ▼
                ┌──────────────────┐         ┌───────────────┐
                │ Azure Std LB     │         │ Bastion PIP   │
                │ (zone-redundant) │         └──────┬────────┘
                │ probe TCP 9000   │                │
                └───────┬──────────┘                │
  ┌─────────────────────┼───────────────────────────┼─────────────────────────────┐
  │ VNet 10.20.0.0/16   │                           │                             │
  │  snet-public  10.20.2.0/24 ── VIP (= ALB IP), SNIP .10 / .11                  │
  │  snet-mgmt    10.20.1.0/24 ── NSIP .10 / .11, agent .20, bastion .30 ── NAT GW ─► Internet
  │  snet-private 10.20.3.0/24 ── SNIP .10 / .11, web0 .20, web1 .21 ──── NAT GW ─► Internet
  │                                                                               │
  │        vpx0 (zone 1, initial primary) ◄── HA-INC ──► vpx1 (zone 2, secondary) │
  │                 │ LB vserver on the VIP, round robin, HTTP 80                 │
  │                 └────────────► web0 (zone 1) / web1 (zone 2), Apache          │
  └───────────────────────────────────────────────────────────────────────────────┘

  VNet 10.30.0.0/24 (not peered) ── demo desktop, own public IP ── 80/443 ──► ALB VIP
```

| Component | Detail |
|---|---|
| NetScaler VPX × 2 | `Standard_D8s_v5`, 3 NICs (management / public / private), zones 1 and 2, HA in INC mode |
| Image | `citrix:netscalervpx-141:netscaler_141_byol_private:141.73.49` (BYOL, one build below the **141.73.058** upgrade target) |
| Azure Load Balancer | Standard, zone-redundant public frontend, floating IP, TCP 9000 HA probe, rules for `alb_ports` (80/443) |
| Bastion | Ubuntu 24.04, `Standard_D2als_v6`, SSH keys only, in snet-mgmt |
| Console agent | `netscaler_console_agent:netscaler_agent_service`, `Standard_D4s_v3`, no public IP, auto-registers on first boot |
| Web servers × 2 | Ubuntu 24.04 **minimal**, `Standard_D2als_v6`, zones 1 and 2, Apache serving the Driftwood Ale Works site (`web/site`), no public IPs |
| Demo desktop | Windows Server 2025 Datacenter (desktop experience, Edge, manual patching), `Standard_D2als_v6`, in its own unpeered VNet with its own public IP. An outside client for the geo blocklist demo. Skip it with `deploy_demo_desktop = false` |
| NAT gateway | Explicit outbound for snet-mgmt and snet-private (apt and git on the web servers). Default outbound access is disabled on every subnet |
| Auto-shutdown | **Every VM** deallocates daily at **18:00 Eastern** (DST-aware). Each VM has its own schedule |

### Firewalling

| NSG | Inbound allowed from the internet |
|---|---|
| `nsg-mgmt` | TCP 22 to the bastion (10.20.1.30) from `controlling_cidrs` only. Optionally 22/443 to NSIPs (`nsip_public_ip_enabled`) |
| `nsg-public` | TCP `alb_ports` from `controlling_cidrs` and the demo desktop's public IP (traffic reaching the VIP through the ALB) |
| `nsg-desktop` | TCP 3389 (RDP) to the demo desktop from `controlling_cidrs` only |
| `nsg-private` | Nothing. Inside the VNet, the web servers accept only TCP 80 from the NetScaler SNIPs (10.20.3.10/.11) and TCP 22 from the bastion |

VNet-internal traffic (HA heartbeats/sync, agent ↔ NSIP, bastion → NSIP) and Azure LB health probes are
allowed by Azure's default rules. NSIPs and the agent have **no public IPs**. You manage them through the bastion.

## Cost (canadacentral retail, USD, approx.)

| Item | Per hour while running | Billed when VMs are off? |
|---|---|---|
| 2 × D8s_v5 (VPX) | $0.856 | No |
| D4s_v3 (agent) | $0.222 | No |
| D2als_v6 (bastion) | $0.090 | No |
| 2 × D2als_v6 (web servers) | $0.180 | No |
| D2als_v6 Windows (demo desktop, licence included) | ≈ $0.18 | No |
| Standard LB (≤5 rules), NAT gateway, 4 × public IP, disks | ≈ $0.11 | **Yes**, about $80/month baseline |

That works out to about **$1.50/hr** for compute. With the 18:00 auto-shutdown and roughly 9 h/day on weekdays, expect around
$365/month all-in. Start the demo desktop only when you need it to bring that down. Run `terraform destroy` between test cycles to drop it to $0.

## Prerequisites

1. Have Citrix enable the NetScaler VPX private plans for your subscription. The lab deploys 14.1 BYOL by default.
   To use another plan, set `vpx_image_offer` and `vpx_image_sku` together. The FIPS plans use different offer names:

   | Plan | `vpx_image_offer` | `vpx_image_sku` |
   |---|---|---|
   | VPX 14.1 BYOL (default) | `netscalervpx-141` | `netscaler_141_byol_private` |
   | VPX 13.1 BYOL | `netscalervpx-131` | `netscaler_131_byol_private` |
   | VPX 14.1 FIPS BYOL | `adcvpxfips-14-1` | `netscaler_141_fips_byol_private` |
   | VPX 13.1 FIPS BYOL | `adcvpxfips-13-1` | `netscaler_131_fips_byol_private` |

   Check that a plan is enabled in your region (it only appears once Citrix has added your subscription), and which
   builds it offers for `vpx_image_version`:

   ```bash
   az vm image list-skus -l canadacentral -p citrix -f netscalervpx-141 -o table
   az vm image list -l canadacentral -p citrix -f netscalervpx-141 -s netscaler_141_byol_private --all -o table
   ```

2. Accept the Marketplace terms once per subscription for each plan you deploy:

   ```bash
   az vm image terms accept --publisher citrix --offer netscalervpx-141 --plan netscaler_141_byol_private
   az vm image terms accept --publisher citrix --offer netscaler_console_agent --plan netscaler_agent_service
   ```

3. Put your SSH public keys (contents, not paths) in `ssh_public_keys`. Every key is installed on every VM.
4. In NetScaler Console, go to **Infrastructure > Agents > Set up agent** and copy the **service URL** and
   **activation code**. The activation code is single-use.
5. Get your public IP for `controlling_cidrs`: `curl -s https://ifconfig.me`.

## Inputs from GitHub secrets and variables

Every input can be supplied as a `TF_VAR_<name>` environment variable, so a workflow can map repository
secrets and variables straight through. Lists use JSON syntax.

| Input | Store as | Example value |
|---|---|---|
| `adc_admin_password`, `rpc_node_password`, `agent_admin_password`, `desktop_admin_password` | Secret | — |
| `agent_activation_code` | Secret | — |
| `agent_service_url` | Variable | `xxxx.agent.adm.cloud.com` |
| `controlling_cidrs` | Variable | `["203.0.113.10/32"]` |
| `deploy_demo_desktop` | Variable (optional, default `true`) | `false` |
| `ssh_public_keys` | Variable (public keys aren't secret) | `["ssh-ed25519 AAAA... one","ssh-ed25519 AAAA... two"]` |

```yaml
env:
  TF_VAR_adc_admin_password:    ${{ secrets.ADC_ADMIN_PASSWORD }}
  TF_VAR_rpc_node_password:     ${{ secrets.RPC_NODE_PASSWORD }}
  TF_VAR_agent_admin_password:  ${{ secrets.AGENT_ADMIN_PASSWORD }}
  TF_VAR_agent_activation_code: ${{ secrets.AGENT_ACTIVATION_CODE }}
  TF_VAR_desktop_admin_password: ${{ secrets.DESKTOP_ADMIN_PASSWORD }}
  TF_VAR_agent_service_url:     ${{ vars.AGENT_SERVICE_URL }}
  TF_VAR_controlling_cidrs:     ${{ vars.CONTROLLING_CIDRS }}
  TF_VAR_ssh_public_keys:       ${{ vars.SSH_PUBLIC_KEYS }}
```

## Pipeline (`.github/workflows/azure-lab.yml`)

| Trigger | Runs |
|---|---|
| PR to `main` touching `azure-lab/**` | fmt, validate, plan (summary in the run page) |
| Push to `main` | plan, then **apply**, which waits for approval on the `azure-lab` environment |
| Manual run (from `main`) | `plan`, `apply` or `destroy`. Apply and destroy wait for approval |

* **Azure login:** OIDC through the `github-ns-firmware-automation` app registration, which has Contributor on `rg-nsfw-lab` only.
  There's no client secret. One-time setup is in [`bootstrap/bootstrap.sh`](../bootstrap/bootstrap.sh); run it from
  Git Bash with `MSYS_NO_PATHCONV=1`.
* **State:** `driftwoodtfstate/ns-firmware-lab/azure-lab.tfstate`, the shared lab state account, accessed with Entra ID auth only.
* **Resource group:** `rg-nsfw-lab` is created by the bootstrap, not by Terraform. The pipeline identity can't create resource groups.
* **Public repo:** the saved plan file is never uploaded as an artifact because it holds secrets in clear text. The gated job
  re-plans and applies in the same job.

## Deploy

Normally you deploy through the pipeline: merge to `main`, or run the workflow manually with `apply`, then approve.

Locally you need `az login` and **Storage Blob Data Contributor** on the `ns-firmware-lab` container:

```bash
cp terraform.tfvars.example terraform.tfvars   # fill in values
terraform init
terraform plan -out tfplan
terraform apply tfplan
```

Allow 5 to 10 minutes after apply for both VPXs to apply their pre-boot config and form the HA pair, and for
the agent to show as **Up** in Console.

## After deploy

1. Open the bastion with GUI tunnels: run `terraform output -raw bastion_ssh`, then browse to
   <https://localhost:8443> (vpx0) and <https://localhost:8444> (vpx1).
2. Check HA from the bastion: `ssh nsroot@10.20.1.10 "show ha node"`. vpx0 should be Primary and vpx1
   Secondary, with INC ENABLED on both.
3. In Console, go to **Infrastructure > Instances > NetScaler > Add**. Add `10.20.1.10` and `10.20.1.11` through the new
   agent. Console discovers them as an HA pair.
4. Apply the NetScaler configuration: the Driftwood LB vserver on the VIP, round robin across both web servers.
   It's Terraform in [`netscaler-config/`](../netscaler-config/README.md), applied through Console by its own workflow.
5. Check the site from your IP: `curl -sI http://<alb_public_ip>/ | grep -i x-served-by`. Repeat it and the
   header alternates between `nsfw-lab-web0` and `nsfw-lab-web1`. The ALB probe only succeeds on the primary, so
   traffic always enters through the active node.
6. Upload the 14.1-73.58 build to Console, ready for the upgrade job.

## Start / stop

```bash
az vm start      --ids $(terraform output -json vm_ids | jq -r '.[]')
az vm deallocate --ids $(terraform output -json vm_ids | jq -r '.[]')
```

Start vpx0 before vpx1 if you want vpx0 to come back as primary.

## Notes

* `source_image_reference` and `custom_data` are listed in `ignore_changes` on the VPXs. Firmware is upgraded in place
  by Console, so changing `vpx_image_version` later will **not** rebuild the VMs.
* The pre-boot config, which includes the RPC node password, is stored in the VM's custom data. Use lab-only passwords.
* An unlicensed BYOL VPX runs at reduced throughput, which is fine for upgrade demos. To license it, allocate pooled licences
  from Console.
* Accelerated networking is left off. Enable it on the VPX NICs if you need throughput testing.
