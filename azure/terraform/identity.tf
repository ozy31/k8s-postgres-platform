locals {
  # "orders/orders-db" -> { namespace = "orders", cluster = "orders-db" }
  databases = {
    for key, db in var.databases : key => merge(db, {
      namespace = split("/", key)[0]
      cluster   = split("/", key)[1]
    })
  }
}

# One managed identity per database cluster. A shared identity would let
# any team's backup sidecar read every other team's backups.
resource "azurerm_user_assigned_identity" "postgres" {
  for_each = local.databases

  name                = "id-pg-${each.value.namespace}-${each.value.cluster}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

# CNPG creates a service account named after the cluster and runs every
# instance (and the Barman Cloud sidecar) under it. That is the only
# subject this identity trusts.
resource "azurerm_federated_identity_credential" "postgres" {
  for_each = local.databases

  name      = "aks-${each.value.namespace}-${each.value.cluster}"
  parent_id = azurerm_user_assigned_identity.postgres[each.key].id
  audience  = ["api://AzureADTokenExchange"]
  issuer    = var.oidc_issuer_url
  subject   = "system:serviceaccount:${each.value.namespace}:${each.value.cluster}"
}

# Data-plane role, scoped to the container, not the account. Barman writes
# under <container>/<serverName>/, so each cluster could be narrowed further
# with an ABAC condition on the blob path if teams must not read each
# other's prefixes.
resource "azurerm_role_assignment" "backups" {
  for_each = local.databases

  scope                = azurerm_storage_container.postgres.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.postgres[each.key].principal_id
  principal_type       = "ServicePrincipal"
}
