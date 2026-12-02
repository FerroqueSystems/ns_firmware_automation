#############################################
# Syslog to NetScaler Console Service: every log level, sent to the Console
# agent (UDP 514), which forwards it to Console. Messages appear under
# Infrastructure > Events > Syslog Messages. Bound globally, so it covers
# the whole appliance, not just Driftwood.
#############################################

resource "citrixadc_auditsyslogaction" "console" {
  name                = "syslog_console_agent"
  serverip            = local.agent_ip
  serverport          = 514
  transport           = "UDP"
  loglevel            = ["ALL"]
  userdefinedauditlog = "YES"
}

resource "citrixadc_auditsyslogpolicy" "console" {
  name   = "syslog_console_policy"
  rule   = "true"
  action = citrixadc_auditsyslogaction.console.name
}

resource "citrixadc_auditsyslogglobal_auditsyslogpolicy_binding" "console" {
  policyname     = citrixadc_auditsyslogpolicy.console.name
  priority       = 100
  globalbindtype = "SYSTEM_GLOBAL"
}
