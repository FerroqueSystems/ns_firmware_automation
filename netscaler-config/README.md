# NetScaler configuration

Terraform for the configuration *on* the NetScaler HA pair that [`azure-lab/`](../azure-lab/README.md) deploys.
It covers five areas: the Driftwood Ale Works site, Console analytics for it, syslog to Console, an IP
reputation drop policy, and a geo blocklist.

| File | Object | Name | Detail |
|---|---|---|---|
| `driftwood.tf` | Features | | LB, AppFlow, IP reputation and Responder enabled |
| | Servers | `srv_driftwood_web0`, `srv_driftwood_web1` | 10.20.3.20 and .21, from the `web_private_ips` output in the azure-lab state |
| | Monitor | `mon_driftwood_http` | HTTP `HEAD /`, expects 200, every 5 s |
| | Service group | `sg_driftwood_http` | HTTP, both servers on port 80, inserts `X-Forwarded-For` |
| | LB vserver | `lb_vs_driftwood_http` | HTTP on the VIP (`alb_public_ip`) port 80, round robin, no persistence |
| `analytics.tf` | AppFlow collector | `af_console_agent_logstream` | The Console agent (`agent_private_ip`, 10.20.1.20), logstream on TCP 5557 |
| | AppFlow params | (global) | HTTP URL, host, method, user agent, referer, content type and `X-Forwarded-For`, plus metrics, events and audit logs |
| | AppFlow action and policy | `af_console_action`, `af_console_policy` | Web Insight to the collector, for all traffic (`true`) |
| | Binding | | Policy bound to `lb_vs_driftwood_http` (request, priority 100) |
| `syslog.tf` | Syslog action | `syslog_console_agent` | The Console agent on UDP 514, log level **ALL**, plus user-defined audit messages |
| | Syslog policy | `syslog_console_policy` | `true`, bound globally (`SYSTEM_GLOBAL`, priority 100), so it covers the whole appliance |
| `ip-reputation.tf` | Audit message action | `am_iprep_drop` | Logs each dropped client and its destination (goes to Console through the global syslog policy) |
| | Responder policy | `rp_iprep_drop_malicious` | `CLIENT.IP.SRC.IPREP_IS_MALICIOUS`, plus any `iprep_demo_block_ips`, then DROP |
| | Binding | | Global, request default, priority 100, so it covers every vserver |
| `geo-blocklist.tf` | Policy dataset (IPv4) | `ds_geo_blocklist` | The demo desktop's public IP (azure-lab `demo_desktop_public_ip`, while `geo_block_demo_desktop` is true) plus `geo_blocklist_ips` |
| | Responder action | `ra_geo_block_403` | 403 *Access denied* page naming the blocked address |
| | Audit message action and policy | `am_geo_block`, `rp_geo_block` | Exact match against the dataset (`TYPECAST_TEXT_T.EQUALS_ANY`), bound globally at priority 200 |
| `save.tf` | Config save | | Saves the running config at the end of an apply, but only when something changed |

**Where it shows up in Console:** analytics for `lb_vs_driftwood_http` appear under **Applications** and
**Analytics > Web Insight**, and syslog appears under **Infrastructure > Events > Syslog Messages**. Console only shows analytics for
licensed virtual servers. If the vserver has no data after some traffic, check **Settings > Licensing & Analytics
Config**.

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
* IP reputation needs a Premium licence (`Reputation: YES` in `show license`). The appliance also needs DNS and
  outbound HTTPS from the NSIP to download the Webroot database.
* `iprep_demo_block_ips` (the `IPREP_DEMO_BLOCK_IPS` repo variable, a JSON list) adds addresses to the drop policy,
  for showing a live drop. Leave it unset normally. The demo runbook is
  [`docs/demo-ip-reputation.md`](../docs/demo-ip-reputation.md).
* The geo blocklist's entries come from two repo variables. `GEO_BLOCK_DEMO_DESKTOP` (default `true`) blocks the
  demo desktop. `GEO_BLOCKLIST_IPS` is a JSON list of other single IPv4 addresses. The demo runbook is
  [`docs/demo-geo-blocklist.md`](../docs/demo-geo-blocklist.md).
