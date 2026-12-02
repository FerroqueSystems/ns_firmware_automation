#############################################
# Console analytics (Web Insight) for the Driftwood LB vserver.
# AppFlow records go to the Console agent over logstream (TCP 5557). The
# agent forwards them to Console Service, which shows them under
# Applications and Web Insight for lb_vs_driftwood_http.
#
# Console only displays analytics for licensed virtual servers: check
# Settings > Licensing & Analytics Config if the vserver doesn't show data.
#############################################

resource "citrixadc_appflowcollector" "console" {
  name      = "af_console_agent_logstream"
  ipaddress = local.agent_ip
  port      = 5557
  transport = "logstream"

  depends_on = [citrixadc_nsfeature.lab]
}

# Global AppFlow settings: which HTTP details Web Insight records.
resource "citrixadc_appflowparam" "lab" {
  httpurl           = "ENABLED"
  httphost          = "ENABLED"
  httpmethod        = "ENABLED"
  httpuseragent     = "ENABLED"
  httpreferer       = "ENABLED"
  httpcontenttype   = "ENABLED"
  httpxforwardedfor = "ENABLED"
  metrics           = "ENABLED"
  events            = "ENABLED"
  auditlogs         = "ENABLED"

  depends_on = [citrixadc_nsfeature.lab]
}

resource "citrixadc_appflowaction" "console" {
  name       = "af_console_action"
  collectors = [citrixadc_appflowcollector.console.name]
  webinsight = "ENABLED"
}

resource "citrixadc_appflowpolicy" "console" {
  name   = "af_console_policy"
  rule   = "true"
  action = citrixadc_appflowaction.console.name
}

resource "citrixadc_lbvserver_appflowpolicy_binding" "driftwood" {
  name                   = citrixadc_lbvserver.driftwood_http.name
  policyname             = citrixadc_appflowpolicy.console.name
  priority               = 100
  bindpoint              = "REQUEST"
  gotopriorityexpression = "END"
}
