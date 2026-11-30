# Plan-only tests with a mocked provider: no Azure credentials, no
# resources. They pin the decisions that would be dangerous to lose in a
# refactor.

mock_provider "azurerm" {
  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id"
      principal_id = "11111111-1111-1111-1111-111111111111"
      client_id    = "22222222-2222-2222-2222-222222222222"
    }
  }
  mock_resource "azurerm_storage_account" {
    defaults = {
      id                    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/stpgbackupstest"
      primary_blob_endpoint = "https://stpgbackupstest.blob.core.windows.net/"
    }
  }
}

variables {
  subscription_id            = "00000000-0000-0000-0000-000000000000"
  resource_group_name        = "rg-postgres-test"
  cluster_id                 = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ContainerService/managedClusters/aks"
  oidc_issuer_url            = "https://issuer.example/"
  backup_account_name        = "stpgbackupstest"
  private_endpoint_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/v/subnets/pe"
  blob_private_dns_zone_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
  databases = {
    "orders/orders-db"     = {}
    "payments/payments-db" = { retention_days = 30 }
  }
}

run "federated_subject_is_the_cnpg_service_account" {
  command = plan

  assert {
    condition     = azurerm_federated_identity_credential.postgres["orders/orders-db"].subject == "system:serviceaccount:orders:orders-db"
    error_message = "The federated credential must trust exactly the cluster's service account."
  }
}

run "one_identity_per_database" {
  command = plan

  assert {
    condition     = length(azurerm_user_assigned_identity.postgres) == 2
    error_message = "Each database cluster needs its own identity."
  }
}

run "backup_account_is_keyless_and_private" {
  command = plan

  assert {
    condition = (
      !azurerm_storage_account.backups.shared_access_key_enabled &&
      !azurerm_storage_account.backups.public_network_access_enabled &&
      azurerm_storage_account.backups.network_rules[0].default_action == "Deny"
    )
    error_message = "Backups must be reachable only privately and only with Entra tokens."
  }
}

run "postgres_pool_is_tainted_zonal_and_fixed" {
  command = plan

  assert {
    condition = (
      contains(azurerm_kubernetes_cluster_node_pool.postgres.node_taints, "workload=postgres:NoSchedule") &&
      length(azurerm_kubernetes_cluster_node_pool.postgres.zones) == 3 &&
      !azurerm_kubernetes_cluster_node_pool.postgres.auto_scaling_enabled
    )
    error_message = "The Postgres pool must be tainted, span three zones and not autoscale."
  }
}

run "retention_defaults_to_14_days" {
  command = plan

  assert {
    condition     = output.backup_retention["orders/orders-db"] == "14d" && output.backup_retention["payments/payments-db"] == "30d"
    error_message = "Retention must default to 14d and honour overrides."
  }
}

run "rejects_uneven_zone_capacity" {
  command = plan

  variables {
    node_pool = { node_count = 4 }
  }

  expect_failures = [var.node_pool]
}

run "rejects_bad_database_key" {
  command = plan

  variables {
    databases = { "orders" = {} }
  }

  expect_failures = [var.databases]
}

run "no_alert_rules_without_a_workspace" {
  command = plan

  assert {
    condition     = length(azurerm_monitor_alert_prometheus_rule_group.postgres) == 0
    error_message = "Alert rules need a Monitor workspace; without one none are planned."
  }
}

run "alert_rules_come_from_the_promtool_tested_file" {
  command = plan

  variables {
    monitor_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Monitor/accounts/amw"
  }

  assert {
    condition     = length(azurerm_monitor_alert_prometheus_rule_group.postgres) == 3
    error_message = "Expected one rule group per group in postgres/base/prometheusrule.yaml."
  }

  assert {
    condition = anytrue([
      for r in azurerm_monitor_alert_prometheus_rule_group.postgres["postgres.availability"].rule :
      r.alert == "PostgresInstanceDown" && r["for"] == "PT2M" && r.severity == 0
    ])
    error_message = "PostgresInstanceDown must keep its 2m window and critical severity."
  }
}
