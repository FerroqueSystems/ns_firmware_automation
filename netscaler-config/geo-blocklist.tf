#############################################
# Geo blocklist: an IPv4 policy dataset of client addresses to refuse, and a
# global responder policy that answers them with a 403 "Access denied" page
# instead of passing them to a backend. Each block writes an audit message,
# which the global syslog policy (syslog.tf) sends to Console.
#
# In production a dataset like this is fed from a geolocation or proxy/VPN
# source (see Ferroque's article on IP blocklists with real-time proxy and
# VPN detection). For the demo it holds the lab's demo desktop
# (azure-lab desktop.tf), plus any addresses in var.geo_blocklist_ips.
#
# The GUI demo (docs/demo-geo-blocklist.md) builds the same thing as a
# Console configuration job under *_job names, so the two never collide.
#############################################

locals {
  # Null until azure-lab has deployed the demo desktop.
  demo_desktop_ip = try(data.terraform_remote_state.lab.outputs.demo_desktop_public_ip, null)

  geo_blocklist = toset(concat(
    var.geo_blocklist_ips,
    var.geo_block_demo_desktop && local.demo_desktop_ip != null ? [local.demo_desktop_ip] : [],
  ))
}

resource "citrixadc_policydataset" "geo_blocklist" {
  name    = "ds_geo_blocklist"
  type    = "ipv4"
  comment = "Client addresses refused by rp_geo_block (managed by Terraform)"
}

resource "citrixadc_policydataset_value_binding" "geo_blocklist" {
  for_each = local.geo_blocklist
  name     = citrixadc_policydataset.geo_blocklist.name
  value    = each.value
  comment  = each.value == local.demo_desktop_ip ? "Demo desktop" : "geo_blocklist_ips"
}

# 403 page that names the blocked address.
resource "citrixadc_responderaction" "geo_block" {
  name   = "ra_geo_block_403"
  type   = "respondwith"
  target = "\"HTTP/1.1 403 Forbidden\\r\\nContent-Type: text/html\\r\\nCache-Control: no-store\\r\\nConnection: close\\r\\n\\r\\n<html><head><title>Access denied</title></head><body style='font-family:sans-serif;text-align:center;padding-top:10%'><h1>Access denied</h1><p>Requests from \" + CLIENT.IP.SRC + \" are blocked by policy.</p></body></html>\""

  depends_on = [citrixadc_nsfeature.lab]
}

resource "citrixadc_auditmessageaction" "geo_block" {
  name              = "am_geo_block"
  loglevel          = "INFORMATIONAL"
  stringbuilderexpr = "\"Geo blocklist: refused client \" + CLIENT.IP.SRC + \" to \" + CLIENT.IP.DST + \":\" + CLIENT.TCP.DSTPORT"
}

# Exact text match against the dataset, so 10.1.1.1 never matches 110.1.1.10.
resource "citrixadc_responderpolicy" "geo_block" {
  name      = "rp_geo_block"
  rule      = "CLIENT.IP.SRC.TYPECAST_TEXT_T.EQUALS_ANY(\"${citrixadc_policydataset.geo_blocklist.name}\")"
  action    = citrixadc_responderaction.geo_block.name
  logaction = citrixadc_auditmessageaction.geo_block.name
  comment   = "Refuse clients in ds_geo_blocklist with a 403 page (managed by Terraform)"

  depends_on = [citrixadc_nsfeature.lab]
}

resource "citrixadc_responderglobal_responderpolicy_binding" "geo_block" {
  policyname             = citrixadc_responderpolicy.geo_block.name
  priority               = 200
  gotopriorityexpression = "END"
  type                   = "REQ_DEFAULT"
}
