#############################################
# Driftwood Ale Works: HTTP load balancing on the NetScaler HA pair.
# Round robin across the two Apache backends from azure-lab, on the VIP
# (the Azure LB public IP, already configured on both nodes at first boot).
#############################################

data "terraform_remote_state" "lab" {
  backend = "azurerm"
  config  = merge(var.lab_state, { use_azuread_auth = true })
}

locals {
  vip    = data.terraform_remote_state.lab.outputs.alb_public_ip
  web_ip = data.terraform_remote_state.lab.outputs.web_private_ips
  # Console agent: receives AppFlow (logstream) and syslog for Console Service.
  agent_ip = data.terraform_remote_state.lab.outputs.agent_private_ip
  web = {
    for i, ip in local.web_ip : "web${i}" => ip
  }
}

# Features used across this config (LB for Driftwood, AppFlow for Console analytics).
resource "citrixadc_nsfeature" "lab" {
  lb      = true
  appflow = true
  # Off until the IP reputation demo turns them on (Console job, then Terraform).
  # Explicit, because removing an attribute leaves the feature as it is.
  rep       = false
  responder = false
}

resource "citrixadc_server" "web" {
  for_each  = local.web
  name      = "srv_driftwood_${each.key}"
  ipaddress = each.value
}

resource "citrixadc_lbmonitor" "driftwood_http" {
  monitorname = "mon_driftwood_http"
  type        = "HTTP"
  httprequest = "HEAD /"
  respcode    = ["200"]
  interval    = 5
  resptimeout = 2
}

resource "citrixadc_servicegroup" "driftwood_http" {
  servicegroupname = "sg_driftwood_http"
  servicetype      = "HTTP"
  # Pass the client address to Apache (logged via mod_remoteip).
  cip           = "ENABLED"
  cipheader     = "X-Forwarded-For"
  usip          = "NO"
  useproxyport  = "YES"
  healthmonitor = "YES"

  depends_on = [citrixadc_nsfeature.lab]
}

resource "citrixadc_servicegroup_servicegroupmember_binding" "web" {
  for_each         = citrixadc_server.web
  servicegroupname = citrixadc_servicegroup.driftwood_http.servicegroupname
  servername       = each.value.name
  port             = 80
}

resource "citrixadc_servicegroup_lbmonitor_binding" "driftwood_http" {
  servicegroupname = citrixadc_servicegroup.driftwood_http.servicegroupname
  monitorname      = citrixadc_lbmonitor.driftwood_http.monitorname
}

resource "citrixadc_lbvserver" "driftwood_http" {
  name            = "lb_vs_driftwood_http"
  servicetype     = "HTTP"
  ipv46           = local.vip
  port            = 80
  lbmethod        = "ROUNDROBIN"
  persistencetype = "NONE"

  depends_on = [citrixadc_nsfeature.lab]
}

resource "citrixadc_lbvserver_servicegroup_binding" "driftwood_http" {
  name             = citrixadc_lbvserver.driftwood_http.name
  servicegroupname = citrixadc_servicegroup.driftwood_http.servicegroupname
}

output "driftwood_url" {
  description = "The Driftwood site through the NetScaler VIP (reachable from controlling_cidrs)."
  value       = "http://${local.vip}/"
}
