# Demo: IP reputation, from a Console job to Terraform

This runbook records a demo in two halves:

1. **By hand in NetScaler Console Service:** a configuration job enables IP reputation (Webroot) and Responder.
   It then adds a global policy that drops traffic from any client the reputation service flags as malicious.
2. **As code:** the same policy, from [`netscaler-config/ip-reputation.tf`](../netscaler-config/ip-reputation.tf),
   is applied by the pipeline to the same HA pair.

The two halves use different object names, so they never collide, whatever order they run in:

| Object | Console job (part 1) | Terraform (part 2) |
|---|---|---|
| Features | `reputation`, `responder` | Same (`citrixadc_nsfeature.lab`) |
| Audit message action | `am_iprep_drop_job` | `am_iprep_drop` |
| Responder policy | `rp_iprep_drop_job` | `rp_iprep_drop_malicious` |
| Global binding | Priority 110, `REQ_DEFAULT` | Priority 100, `REQ_DEFAULT` |

Console and NetScaler menu labels below are from the current GUI. If a label differs on screen, follow the
screen and fix this file during the rehearsal.

---

## Before recording

### Lab

1. Start the VMs in order: agent, bastion, vpx0, vpx1, web0, web1. Wait about 5 minutes for the VPXs to boot.
2. Open the GUI tunnel from home (through WSL, where the key is):

   ```powershell
   wsl -e ssh -L 8443:10.20.1.10:443 -L 8444:10.20.1.11:443 azureuser@52.138.44.121
   ```

   vpx0 is https://localhost:8443 and vpx1 is https://localhost:8444. For the CLI, run `ssh nsroot@10.20.1.10`
   from the bastion.
3. On vpx0, run `show ha node`. vpx0 should be **Primary**. If it isn't, run `force ha failover` on the primary.
4. Open http://4.204.154.152/ and check that the Driftwood site loads.

### Prerequisites on the appliance (vpx0 CLI)

| Check | Command | Expect |
|---|---|---|
| Licence | `show license` | `Reputation: YES` (Premium edition) |
| DNS | `show dns nameserver` | At least one nameserver, state UP. The appliance resolves the Webroot service by name |
| Both instances managed | Console: **Infrastructure > Instances > NetScaler** | vpx0 and vpx1 UP, through the lab agent |

The NSIP's outbound HTTPS already goes through the NAT gateway on the management subnet. If DNS shows no
nameserver, stop and add one in Terraform (`citrixadc_dnsnameserver`) before recording. Don't add it by hand.

### Order of recording

* Record **part 1 before merging the Terraform PR**. Then the job visibly turns the features on. Once Terraform
  has applied, the features are already on and part 1 still works, but it's less of a story.
* Rehearse part 1 once, off camera. Afterwards, run the [cleanup job](#after-recording) so the real take starts
  clean.

### Screen setup for Camtasia

* Browser at 125% zoom, bookmarks bar hidden, notifications off.
* Have these tabs open in order:
  1. Console, **Infrastructure > Configuration > Configuration Jobs**
  2. vpx0 GUI (https://localhost:8443)
  3. The GitHub PR
  4. GitHub **Actions > netscaler-config**
  5. http://4.204.154.152/
* VS Code open on `netscaler-config/ip-reputation.tf`.
* **Keep off camera:** the repo's **Settings > Secrets and variables** page (it shows the Console API client ID),
  the Citrix Cloud API access page, and the bastion SSH window (it shows the key path and the bastion IP). Set
  GitHub variables from a terminal instead (part 2, scene 6).

---

## Part 1: by hand, with a Console configuration job

### Scene 1: starting point (vpx0 GUI)

1. **System > Settings > Configure Advanced Features**: point out that **IP Reputation** and **Responder** are
   off.
2. **AppExpert > Responder > Policies**: no policies yet.

### Scene 2: create the configuration job (Console)

1. Go to **Infrastructure > Configuration > Configuration Jobs** and click **Create Job**.
2. **Job name:** `IP reputation - drop malicious clients`. **Instance type:** NetScaler.
3. In the configuration editor, type commands directly (command type CLI/SSH, no template) and paste:

   ```
   enable ns feature reputation responder
   add audit messageaction am_iprep_drop_job INFORMATIONAL "\"IP reputation drop: client \" + CLIENT.IP.SRC + \" to \" + CLIENT.IP.DST + \":\" + CLIENT.TCP.DSTPORT"
   add responder policy rp_iprep_drop_job "CLIENT.IP.SRC.IPREP_IS_MALICIOUS" DROP -logAction am_iprep_drop_job
   bind responder global rp_iprep_drop_job 110 END -type REQ_DEFAULT
   save ns config
   ```

   **Talking points:**
   * The first line turns on the reputation service and the Responder engine.
   * The audit message records every dropped client and where it was going.
   * The policy asks Webroot whether the client IP is malicious, and drops the traffic without replying if it
     is.
   * Bound globally, the policy covers every vserver on the appliance, not just Driftwood.
4. **Select instances:** **vpx0 (10.20.1.10) only**, the HA primary. Config runs on the primary and HA sync
   copies it to vpx1. Commands sent to the secondary fail.
5. Skip **Variables**, since there are none. Show the **Job Preview** with the commands as they'll run.
6. **Execute:** run now. **On command failure:** stop.
7. Open the job and show the execution summary: every command succeeded.

### Scene 3: verify on the appliance

1. vpx0 GUI, **Configure Advanced Features**: IP Reputation and Responder are now on.
2. **AppExpert > Responder > Policies**: `rp_iprep_drop_job` with its rule and the DROP action.
3. **AppExpert > Responder > Policy Manager** (global, request default): bound at priority 110.
4. Switch to vpx1 (https://localhost:8444): the same policy is there, through HA sync. vpx1 is read-only as
   secondary, which is worth a mention.
5. Optional, from the vpx0 CLI: check that the reputation database downloaded:

   ```
   shell tail -n 20 /var/log/iprep.log
   ```

**Segue:** *"That works, and Console made it repeatable. But it lives in a job history, not in version control.
Let's do the same thing as code."*

---

## Part 2: as code, with Terraform

### Scene 4: walk through the code (VS Code)

[`netscaler-config/ip-reputation.tf`](../netscaler-config/ip-reputation.tf):

* `citrixadc_auditmessageaction.iprep_drop`: the same log message.
* `citrixadc_responderpolicy.iprep_drop`: the same rule and the DROP action.
* `citrixadc_responderglobal_responderpolicy_binding.iprep_drop`: global, priority 100.
* The features live in `driftwood.tf`, in `citrixadc_nsfeature.lab` (`rep` and `responder`).
* The config is saved at the end of every apply that changes something (`save.tf`).

**Talking point:** nobody logs in to a NetScaler. The pipeline finds the HA primary through Console, then
sends the config through the Console agent, the same path the configuration job used.

### Scene 5: PR, plan, apply (GitHub)

1. Open the PR and show the **netscaler-config / Plan** check. The plan adds three objects, plus the config save.
   The features show no change if part 1 already enabled them.
2. Merge the PR. **Actions > netscaler-config** starts plan, then apply.
3. Approve the **azure-lab** environment and watch the apply finish.
4. vpx0 GUI, **Responder > Policy Manager**: `rp_iprep_drop_malicious` at priority 100, above the job's policy at
   110. Click it and point out the comment *managed by Terraform*.

### Scene 6 (optional): show a real drop

Your own IP won't be on Webroot's list. To show a drop, add your address to the Terraform policy as a demo
entry, then take it out again.

1. Off camera, find your current egress IP (Cato can use any of the pool addresses):

   ```bash
   curl -s https://ifconfig.me
   ```

2. On camera, from a terminal (listing every pool address is safest):

   ```bash
   wsl -e gh variable set IPREP_DEMO_BLOCK_IPS --repo FerroqueSystems/ns_firmware_automation --body '["<your-egress-ip>"]'
   wsl -e gh workflow run netscaler-config.yml --repo FerroqueSystems/ns_firmware_automation -f action=apply
   ```

3. Approve the apply. The plan shows only the policy rule changing:
   `CLIENT.IP.SRC.IPREP_IS_MALICIOUS || CLIENT.IP.SRC.EQ(...)`.
4. Reload http://4.204.154.152/. It hangs and then times out: DROP sends nothing back.
5. vpx0 GUI, **Responder > Policies**: the hit counter for `rp_iprep_drop_malicious` goes up. The GUI tunnel
   keeps working, because it goes to the NSIP, not a vserver.
6. Console, **Infrastructure > Events > Syslog Messages**: the audit message
   `IP reputation drop: client <your IP> to ...`. (Syslog to Console is still being fixed. Check it works before
   relying on this step.)
7. Unblock yourself:

   ```bash
   wsl -e gh variable delete IPREP_DEMO_BLOCK_IPS --repo FerroqueSystems/ns_firmware_automation
   wsl -e gh workflow run netscaler-config.yml --repo FerroqueSystems/ns_firmware_automation -f action=apply
   ```

   Approve the apply, and the site loads again.

---

## After recording

Remove the job's objects so Terraform is the only source of this policy. Create a second configuration job
against vpx0 (on camera, it makes a neat rollback):

```
unbind responder global rp_iprep_drop_job
rm responder policy rp_iprep_drop_job
rm audit messageaction am_iprep_drop_job
save ns config
```

Leave the features on. Terraform manages them now.

Also check that `IPREP_DEMO_BLOCK_IPS` is gone (`wsl -e gh variable list --repo FerroqueSystems/ns_firmware_automation`).
If it's still set, the next apply blocks those addresses again.

### To run the demo again from the start

Once the Terraform PR has merged, the lab no longer matches the starting point. Every apply keeps the policy and
the features on. To reset it:

1. **Remove the job's objects** with the cleanup job above, if you haven't already. Terraform doesn't manage
   them.
2. **Back out the Terraform.** Merge a PR that removes `ip-reputation.tf`, its save-hash entry, the
   `iprep_demo_block_ips` variable and its workflow line. Set `rep = false` and `responder = false` in
   `citrixadc_nsfeature.lab`. The setting has to be explicit, because removing those attributes leaves the
   features on. Approve the apply, which removes the Terraform objects and turns both features off.
3. **Check on vpx0:** **Configure Advanced Features** shows IP Reputation and Responder off, and
   **Responder > Policies** is empty.
4. **Prepare the PR to merge on camera:** a branch that puts the Terraform back, with both features set to
   `true`. Open the PR before the demo so its plan check has already run against the reset lab: three objects
   to add, the features changing, and the config save.

GitHub can't reopen a merged PR, so each run of the demo merges a new PR that puts the Terraform back.

Without a reset, you can still re-record part 1 alone: run the cleanup job, then the part 1 job again. The
features are already on, though, so that step changes nothing on screen.

---

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| The job fails on `enable ns feature reputation` | Not licensed. `show license` must show `Reputation: YES` |
| The job fails on every command | The job targeted the secondary. Re-run it against the primary |
| The `add audit messageaction` line fails to parse | The quotes were changed when pasting. Paste the line as one line, exactly as above |
| The reputation database never downloads (`iprep.log`) | No DNS nameserver, or no outbound HTTPS from the NSIP |
| The Terraform apply fails with *resource already exists* | `rp_iprep_drop_malicious` or `am_iprep_drop` was created by hand. Remove it, or adopt it with an `import` block |
| The site is still blocked after the demo | `IPREP_DEMO_BLOCK_IPS` is still set, or the last apply didn't run |
