# Barman Cloud writes base backups and WAL here. The account is reachable
# only over its private endpoint and only with Entra tokens: no shared key,
# no SAS, no public network.
resource "azurerm_storage_account" "backups" {
  name                = var.backup_account_name
  resource_group_name = var.resource_group_name
  location            = var.location

  account_kind = "StorageV2"
  account_tier = "Standard"
  # Zone-redundant: the backups must survive the zone that took the
  # database with it. GZRS if the DR plan restores in the paired region.
  account_replication_type = "ZRS"

  https_traffic_only_enabled      = true
  min_tls_version                 = "TLS1_2"
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true
  allow_nested_items_to_be_public = false
  public_network_access_enabled   = false

  network_rules {
    default_action = "Deny"
    bypass         = ["AzureServices"]
  }

  blob_properties {
    # A deleted or overwritten backup file can be brought back. Barman
    # deletes old backups itself (retentionPolicy), so soft delete is the
    # guard against a mistake, not the retention mechanism.
    delete_retention_policy {
      days = 7
    }
    container_delete_retention_policy {
      days = 7
    }
  }

  tags = var.tags
}

resource "azurerm_storage_container" "postgres" {
  name                  = "postgres-backups"
  storage_account_id    = azurerm_storage_account.backups.id
  container_access_type = "private"
}

resource "azurerm_private_endpoint" "backups" {
  name                = "pe-${var.backup_account_name}-blob"
  resource_group_name = var.resource_group_name
  location            = var.location
  subnet_id           = var.private_endpoint_subnet_id

  private_service_connection {
    name                           = "blob"
    private_connection_resource_id = azurerm_storage_account.backups.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }

  # The cluster resolves <account>.blob.core.windows.net to the private IP
  # through this zone; without it the pods would try the public endpoint
  # and get 403 from the network rules.
  private_dns_zone_group {
    name                 = "blob"
    private_dns_zone_ids = [var.blob_private_dns_zone_id]
  }

  tags = var.tags
}

# Old base backups are rarely read: move them to cool storage. Barman
# still deletes them at the end of the retention window.
resource "azurerm_storage_management_policy" "backups" {
  storage_account_id = azurerm_storage_account.backups.id

  rule {
    name    = "cool-old-base-backups"
    enabled = true
    filters {
      blob_types   = ["blockBlob"]
      prefix_match = ["postgres-backups/"]
    }
    actions {
      base_blob {
        tier_to_cool_after_days_since_modification_greater_than = 3
      }
    }
  }
}
