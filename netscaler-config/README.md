# NetScaler configuration

Terraform for the configuration *on* the NetScaler HA pair that [`azure-lab/`](../azure-lab/README.md) deploys.
Today that's the Driftwood Ale Works site: an HTTP load-balancing vserver on the VIP, round robin across the two
Apache web servers.

| Object | Name | Detail |
|---|---|---|
| Servers | `srv_driftwood_web0`, `srv_driftwood_web1` | 10.20.3.20 and .21, from the `web_private_ips` output in the azure-lab state |
| Monitor | `mon_driftwood_http` | HTTP `HEAD /`, expects 200, every 5 s |
| Service group | `sg_driftwood_http` | HTTP, both servers on port 80, inserts `X-Forwarded-For` |
| LB vserver | `lb_vs_driftwood_http` | HTTP on the VIP (`alb_public_ip`) port 80, round robin, no persistence |

Each apply ends by saving the running config, but only when something changed.

## How Terraform reaches the NetScalers

The NSIPs are private, and GitHub's runners can't reach them. Instead, the `citrixadc` provider runs in
**NetScaler Console Service proxy mode**:

```text
GitHub runner ──HTTPS──► Console Service (adm.cloud.com) ──► Console agent (10.20.1.20) ──► primary NSIP
```

The provider logs in to Console with a Citrix Cloud API client. It sends every NITRO call with the
`_MPS_API_PROXY_MANAGED_INSTANCE_IP` header, and Console relays the call to that NetScaler. Config goes to the
**HA primary**, and HA propagation copies it to the secondary. The primary changes after a failover or an
upgrade, so each job runs `find-ha-primary.sh` first. That script asks both nodes, through Console, which one is
primary.

State is `driftwoodtfstate/ns-firmware-lab/netscaler-config.tfstate`, next to the azure-lab state.

## Prerequisites

1. **Both NetScalers managed in Console**, added through the lab agent (azure-lab README, *After deploy* step 3).
2. **A Citrix Cloud API client** with access to NetScaler Console. In Citrix Cloud, go to
   **Identity and Access Management > API Access > Create Client**.
3. **GitHub settings** on this repo:

   | Name | Kind | Value |
   |---|---|---|
   | `CONSOLE_CLIENT_ID` | Variable | API client ID |
   | `CONSOLE_CLIENT_SECRET` | Secret | API client secret |
   | `CONSOLE_URL` | Variable (optional) | Console API endpoint. Defaults to `https://adm.cloud.com` (US). EU is `https://eu.adm.cloud.com`, AP South is `https://ap-s.adm.cloud.com` |

## Pipeline (`.github/workflows/netscaler-config.yml`)

| Trigger | Runs |
|---|---|
| PR to `main` touching `netscaler-config/**` | fmt, validate, plan |
| Push to `main` | plan, then **apply**, which waits for approval on the `azure-lab` environment |
| Manual run (from `main`) | `plan`, `apply` or `destroy`. Apply and destroy wait for approval |

It shares a concurrency lock with the azure-lab workflow, so infrastructure and NetScaler changes never run at
the same time.

## Running locally

```bash
az login
export TF_VAR_console_client_id=... TF_VAR_console_client_secret=...
export TF_VAR_ns_primary_ip=10.20.1.10   # whichever node is primary
terraform init
terraform plan
```

## Notes

* Don't also configure these objects by hand on the NetScaler. Terraform would fail creating names that already
  exist. To adopt hand-made objects, use `import` blocks.
* The VIP address itself (`add ip ... -type VIP`) comes from the VPX pre-boot config in azure-lab, not from here.
