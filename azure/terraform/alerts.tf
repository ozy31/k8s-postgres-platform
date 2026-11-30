# The alert rules are not rewritten for Azure: they are read from
# postgres/base/prometheusrule.yaml, the same file promtool unit-tests in
# CI. One source of truth, so a threshold changed there changes here.
locals {
  prometheus_rules = yamldecode(file("${path.module}/../../postgres/base/prometheusrule.yaml"))

  # Prometheus "5m" -> ISO 8601 "PT5M", which is what the Azure API takes.
  iso_duration = {
    for group in local.prometheus_rules.spec.groups : group.name => [
      for rule in group.rules : upper("PT${rule["for"]}")
    ]
  }

  # Azure severities: 0 critical ... 4 verbose.
  severity = {
    critical = 0
    warning  = 2
    info     = 3
  }

  cluster_name = element(split("/", var.cluster_id), 8)
}

resource "azurerm_monitor_alert_prometheus_rule_group" "postgres" {
  for_each = var.monitor_workspace_id == null ? {} : {
    for group in local.prometheus_rules.spec.groups : group.name => group
  }

  name                = replace(each.key, ".", "-")
  resource_group_name = var.resource_group_name
  location            = var.location
  cluster_name        = local.cluster_name
  scopes              = [var.monitor_workspace_id, var.cluster_id]
  rule_group_enabled  = true
  interval            = "PT1M"

  dynamic "rule" {
    for_each = each.value.rules
    content {
      enabled     = true
      alert       = rule.value.alert
      expression  = rule.value.expr
      for         = local.iso_duration[each.key][rule.key]
      severity    = local.severity[rule.value.labels.severity]
      labels      = rule.value.labels
      annotations = rule.value.annotations

      dynamic "action" {
        for_each = var.action_group_id == null ? [] : [var.action_group_id]
        content {
          action_group_id = action.value
        }
      }

      alert_resolution {
        auto_resolved   = true
        time_to_resolve = "PT10M"
      }
    }
  }

  tags = var.tags
}
