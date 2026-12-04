# Demo: geo blocklist dataset, from a Console job to Terraform

This runbook records a demo in two halves, with a before and after view from an outside client:

1. **By hand in NetScaler Console Service:** a configuration job creates an IPv4 policy dataset (the blocklist) and
   a Responder policy that answers anyone in it with a 403 *Access denied* page. The job then adds the demo
   desktop's address. A second job takes the address out again.
2. **As code:** the same dataset and policy, from [`netscaler-config/geo-blocklist.tf`](../netscaler-config/geo-blocklist.tf),
   applied by the pipeline. The demo desktop's address comes from the azure-lab state.

The outside client is the **demo desktop**. It's a Windows VM in its own VNet with its own public IP
(`azure-lab/desktop.tf`), so to the NetScaler it's an ordinary internet client. Your home browser stays unblocked
throughout, which gives you a side-by-side contrast.

**For the webinar:** in production a dataset like this is fed from a geolocation or proxy/VPN detection source.
Ferroque's article covers that, including real-time lookups through an HTTP callout:
[IP blocklists: integrating real-time proxy and VPN detection APIs on NetScaler](https://www.ferroquesystems.com/resource/ip-blocklists-integrating-real-time-proxy-and-vpn-detection-apis-on-netscaler/).

The two halves use different names, so they never collide:

| Object | Console job (part 1) | Terraform (part 2) |
|---|---|---|
| Dataset (IPv4) | `ds_geo_blocklist_job` | `ds_geo_blocklist` |
| Responder action (403 page) | `ra_geo_block_403_job` | `ra_geo_block_403` |
| Audit message action | `am_geo_block_job` | `am_geo_block` |
| Responder policy | `rp_geo_block_job` | `rp_geo_block` |
| Global binding | Priority 210, `REQ_DEFAULT` | Priority 200, `REQ_DEFAULT` |

Console and NetScaler menu labels below are from the current GUI. If a label differs on screen, follow the
screen and fix this file during the rehearsal.

---

## Before recording

### Lab

1. Start the VMs in order: agent, bastion, vpx0, vpx1, web0, web1, then **nsfw-lab-desktop**.
2. Open the GUI tunnel from home (see the [IP reputation runbook](demo-ip-reputation.md#lab)) and check that vpx0 is
   primary.
3. Find the desktop's public IP:

   ```bash
   az vm show -g rg-nsfw-lab -n nsfw-lab-desktop -d --query publicIps -o tsv
   ```

4. RDP to it (`mstsc /v:<desktop IP>`, user `demoadmin`, password from the `DESKTOP_ADMIN_PASSWORD` secret). In
   Edge, open http://4.204.154.152/ and check that the Driftwood site loads. Finish Edge's first-run screens now,
   off camera.
5. In the RDP session, open https://ifconfig.me in a second tab. It should show the same IP as step 3. That's
   the address you'll block.

### Screen setup for Camtasia

* Two windows side by side: the **RDP session** (Edge, Driftwood site) and **your home browser** (Console, vpx0 GUI
  and the same Driftwood URL).
* Use an InPrivate window in Edge on the desktop. Press Ctrl+F5 after each change, so the browser never shows a
  cached copy.
* Keep the RDP connection dialog off camera (it shows the IP and username), along with GitHub's
  **Settings > Secrets and variables** page.

### Order with the IP reputation demo

If both demos run in the same session, do both Console jobs first (IP reputation, then geo), then both Terraform PRs
in the same order. The geo Terraform branch is stacked on the IP reputation one, because both need the
Responder feature turned on.

---

## Part 1: by hand, with Console configuration jobs

### Scene 1: before

1. On the desktop: the Driftwood site loads.
2. In your home browser: the site loads too.
3. vpx0 GUI, **AppExpert > Data Sets**: no blocklist yet.

### Scene 2: create the blocklist job (Console)

1. Go to **Infrastructure > Configuration > Configuration Jobs** and click **Create Job**. **Name:**
   `Geo blocklist - create`. **Instance type:** NetScaler.
2. In the configuration editor, type commands directly and paste:

   ```
   enable ns feature responder
   add policy dataset ds_geo_blocklist_job ipv4 -comment "Geo blocklist (Console job)"
   bind policy dataset ds_geo_blocklist_job $blocked_ip$ -comment "Demo desktop"
   add responder action ra_geo_block_403_job respondwith "\"HTTP/1.1 403 Forbidden\r\nContent-Type: text/html\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n<html><head><title>Access denied</title></head><body style='font-family:sans-serif;text-align:center;padding-top:10%'><h1>Access denied</h1><p>Requests from \" + CLIENT.IP.SRC + \" are blocked by policy.</p></body></html>\""
   add audit messageaction am_geo_block_job INFORMATIONAL "\"Geo blocklist: refused client \" + CLIENT.IP.SRC + \" to \" + CLIENT.IP.DST + \":\" + CLIENT.TCP.DSTPORT"
   add responder policy rp_geo_block_job "CLIENT.IP.SRC.TYPECAST_TEXT_T.EQUALS_ANY(\"ds_geo_blocklist_job\")" ra_geo_block_403_job -logAction am_geo_block_job
   bind responder global rp_geo_block_job 210 END -type REQ_DEFAULT
   save ns config
   ```

   **Talking points:**
   * The dataset is just data, a list of addresses. The policy refers to it by name. To change who's blocked
     later, you change the list and leave the policy alone.
   * `$blocked_ip$` is a **job variable**. Console asks for its value when the job runs, so the same job can be
     reused for any address.
   * The action returns a branded 403 page that names the blocked address, instead of silently dropping the
     traffic.
   * `EQUALS_ANY` is an exact match. A substring match (`CONTAINS_ANY`) would also block 110.1.1.10 when
     10.1.1.1 is on the list.
3. **Select instances:** **vpx0 only**, the HA primary. HA sync copies the config to vpx1.
4. **Variables:** set `blocked_ip` to the desktop's public IP.
5. Show the **Job Preview** (the variable filled in), then **Execute** now, stopping on command failure.
6. Show the execution summary: every command succeeded.

### Scene 3: after

1. On the desktop, press Ctrl+F5: **Access denied**, *Requests from <desktop IP> are blocked by policy.*
2. In your home browser, reload: the site still loads. Only the listed address is blocked.
3. vpx0 GUI:
   * **AppExpert > Data Sets > ds_geo_blocklist_job**: the desktop's address, with the comment *Demo desktop*.
   * **AppExpert > Responder > Policies > rp_geo_block_job**: the hit counter has gone up.

### Scene 4: unblock with a second job

1. Create a job named `Geo blocklist - remove address`, again with the `blocked_ip` variable:

   ```
   unbind policy dataset ds_geo_blocklist_job $blocked_ip$
   save ns config
   ```

2. Run it against vpx0. On the desktop, press Ctrl+F5: the site loads again.

**Talking point:** this is the day-2 operation. Blocking and unblocking is a change to the data, never to the
policy.

**Segue:** *"Two jobs, both repeatable, but the blocklist itself now lives on the appliance and in a job history.
Let's make it code."*

---

## Part 2: as code, with Terraform

### Scene 5: walk through the code (VS Code)

[`netscaler-config/geo-blocklist.tf`](../netscaler-config/geo-blocklist.tf):

* `citrixadc_policydataset.geo_blocklist`: the IPv4 dataset.
* `citrixadc_policydataset_value_binding.geo_blocklist`: one binding per address. The list combines
  `geo_blocklist_ips` with the **demo desktop's IP, read from the azure-lab state**. The lab that built the desktop
  tells the NetScaler config which address to block. Nobody copies an IP by hand.
* The responder action (the 403 page), the audit message action, the policy and the global binding at priority 200.

### Scene 6: PR, plan, apply (GitHub)

1. Before merging, on the desktop: the site loads (the job's entry was removed in scene 4).
2. Open the PR and show the plan: the dataset, one address binding (the desktop), the action, the audit message,
   the policy and the binding, plus the config save.
3. Merge, approve the **azure-lab** environment, and watch the apply.
4. On the desktop, press Ctrl+F5: **Access denied**. In your home browser: still fine.
5. vpx0 GUI, **Data Sets > ds_geo_blocklist**: the desktop's address, commented *Demo desktop*, managed by
   Terraform.

### Scene 7: unblock as code

Run this from a terminal:

```bash
wsl -e gh variable set GEO_BLOCK_DEMO_DESKTOP --repo FerroqueSystems/ns_firmware_automation --body false
wsl -e gh workflow run netscaler-config.yml --repo FerroqueSystems/ns_firmware_automation -f action=apply
```

Approve the apply. The plan removes just the one address binding. On the desktop, press Ctrl+F5: the site loads.

To block other addresses as code, set `GEO_BLOCKLIST_IPS` to a JSON list of single IPv4 addresses, e.g.
`["203.0.113.10","198.51.100.7"]`, and run an apply.

---

## After recording

Remove the job's objects with a configuration job against vpx0:

```
unbind responder global rp_geo_block_job
rm responder policy rp_geo_block_job
rm responder action ra_geo_block_403_job
rm audit messageaction am_geo_block_job
rm policy dataset ds_geo_blocklist_job
save ns config
```

Leave the Responder feature on. Terraform manages it once the IP reputation PR has merged.

`GEO_BLOCK_DEMO_DESKTOP=false` keeps the desktop unblocked on every later apply. To show the Terraform block again,
delete the variable (`wsl -e gh variable delete GEO_BLOCK_DEMO_DESKTOP --repo FerroqueSystems/ns_firmware_automation`)
and run an apply.

Stop the desktop when you're done. It's about $0.18/hr while running.

---

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| The desktop can't load the site even before blocking | The azure-lab apply that allows the desktop's IP to the VIP (`allow-web-from-demo-desktop`) hasn't run, or the desktop's IP changed |
| The job fails on `bind policy dataset` | `blocked_ip` was left empty, or contains a range or CIDR. Use a single address |
| The `add responder action` line fails to parse | The quotes or `\r\n` were changed when pasting. Paste it as one line, exactly as above |
| The desktop isn't blocked after the apply | The Terraform plan shows no address binding: the azure-lab state has no `demo_desktop_public_ip` yet, or `GEO_BLOCK_DEMO_DESKTOP` is `false` |
| The page still shows after unblocking | Browser cache. Use InPrivate and Ctrl+F5 |
| The block works on the desktop but not in the hit counters | Wrong policy: the Terraform policy (priority 200) matches before the job's (210) when the address is in both datasets |
