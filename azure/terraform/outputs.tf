# Paste into the overlay or tenant values: the client ID goes on the
# service account (serviceAccountTemplate annotation), the URL into the
# ObjectStore's destinationPath.
output "workload_identity_client_ids" {
  description = "Client ID per \"namespace/cluster\"."
  value       = { for k, id in azurerm_user_assigned_identity.postgres : k => id.client_id }
}

output "backup_destination_path" {
  value = "${azurerm_storage_account.backups.primary_blob_endpoint}${azurerm_storage_container.postgres.name}/"
}
