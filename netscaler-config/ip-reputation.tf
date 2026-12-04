#############################################
# IP reputation (Webroot): drop traffic from any client address that the
# reputation service flags as malicious, on every vserver, before it reaches
# a backend. Each drop writes an audit message, which the global syslog
# policy (syslog.tf) sends to Console.
#
# The appliance downloads the reputation database itself, so the NSIP needs
# DNS and outbound HTTPS (management subnet -> NAT gateway).
#
# The GUI demo (docs/demo-ip-reputation.md) builds the same policy as a
# Console configuration job under *_job names, so the two never collide.
#############################################

locals {
  # Webroot verdict, plus any demo addresses to block (var.iprep_demo_block_ips).
  iprep_rule = join(" || ", concat(
    ["CLIENT.IP.SRC.IPREP_IS_MALICIOUS"],
    [for ip in var.iprep_demo_block_ips : "CLIENT.IP.SRC.EQ(${ip})"],
  ))
}

resource "citrixadc_auditmessageaction" "iprep_drop" {
  name              = "am_iprep_drop"
  loglevel          = "INFORMATIONAL"
  stringbuilderexpr = "\"IP reputation drop: client \" + CLIENT.IP.SRC + \" to \" + CLIENT.IP.DST + \":\" + CLIENT.TCP.DSTPORT"
}

resource "citrixadc_responderpolicy" "iprep_drop" {
  name      = "rp_iprep_drop_malicious"
  rule      = local.iprep_rule
  action    = "DROP"
  logaction = citrixadc_auditmessageaction.iprep_drop.name
  comment   = "Drop clients with a malicious Webroot IP reputation (managed by Terraform)"

  depends_on = [citrixadc_nsfeature.lab]
}

resource "citrixadc_responderglobal_responderpolicy_binding" "iprep_drop" {
  policyname             = citrixadc_responderpolicy.iprep_drop.name
  priority               = 100
  gotopriorityexpression = "END"
  type                   = "REQ_DEFAULT"
}
