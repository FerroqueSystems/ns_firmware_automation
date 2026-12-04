# Save the running config (the primary propagates it to the secondary).
# The timestamp only changes when the managed config does, so a no-op apply
# doesn't save again. Add each new config area to the hash.
resource "citrixadc_nsconfig_save" "lab" {
  all = true
  timestamp = sha1(jsonencode({
    features = citrixadc_nsfeature.lab
    driftwood = {
      vip     = local.vip
      web     = local.web
      monitor = citrixadc_lbmonitor.driftwood_http
      sg      = citrixadc_servicegroup.driftwood_http
      vserver = citrixadc_lbvserver.driftwood_http
      members = keys(citrixadc_servicegroup_servicegroupmember_binding.web)
      bound   = citrixadc_lbvserver_servicegroup_binding.driftwood_http.id
    }
    analytics = {
      collector = citrixadc_appflowcollector.console
      param     = citrixadc_appflowparam.lab
      action    = citrixadc_appflowaction.console
      policy    = citrixadc_appflowpolicy.console
      bound     = citrixadc_lbvserver_appflowpolicy_binding.driftwood.id
    }
    iprep = {
      message = citrixadc_auditmessageaction.iprep_drop
      policy  = citrixadc_responderpolicy.iprep_drop
      bound   = citrixadc_responderglobal_responderpolicy_binding.iprep_drop.id
    }
    geo = {
      dataset = citrixadc_policydataset.geo_blocklist
      values  = sort(keys(citrixadc_policydataset_value_binding.geo_blocklist))
      action  = citrixadc_responderaction.geo_block
      message = citrixadc_auditmessageaction.geo_block
      policy  = citrixadc_responderpolicy.geo_block
      bound   = citrixadc_responderglobal_responderpolicy_binding.geo_block.id
    }
    syslog = {
      action = citrixadc_auditsyslogaction.console
      policy = citrixadc_auditsyslogpolicy.console
      bound  = citrixadc_auditsyslogglobal_auditsyslogpolicy_binding.console.id
    }
  }))

  concurrent_save_ok       = true
  concurrent_save_retries  = 3
  concurrent_save_interval = "10s"
  concurrent_save_timeout  = "5m"
}
