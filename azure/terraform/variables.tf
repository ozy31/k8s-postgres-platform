variable "subscription_id" {
  description = "Subscription the AKS cluster lives in."
  type        = string
}

variable "location" {
  description = "Region of the cluster and the backup storage account."
  type        = string
  default     = "swedencentral"
}

variable "resource_group_name" {
  description = "Existing resource group for the Postgres platform resources."
  type        = string
}

variable "cluster_id" {
  description = "Resource ID of the existing AKS cluster."
  type        = string
}

variable "oidc_issuer_url" {
  description = "OIDC issuer URL of the AKS cluster (workload identity must be enabled)."
  type        = string
}

variable "node_subnet_id" {
  description = "Subnet for the Postgres node pool. Null uses the cluster default."
  type        = string
  default     = null
}

variable "backup_account_name" {
  description = "Globally unique name of the backup storage account."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.backup_account_name))
    error_message = "Storage account names are 3-24 lowercase letters and digits."
  }
}

variable "private_endpoint_subnet_id" {
  description = "Subnet for the backup account's private endpoint."
  type        = string
}

variable "blob_private_dns_zone_id" {
  description = "ID of the privatelink.blob.core.windows.net zone linked to the cluster VNet."
  type        = string
}

variable "databases" {
  description = <<-EOT
    One entry per CNPG cluster. The key is "<namespace>/<cluster>"; CNPG
    names the instances' service account after the cluster, so that is the
    subject the federated credential trusts.
  EOT
  type = map(object({
    retention_days = optional(number, 14)
  }))

  validation {
    condition     = alltrue([for k in keys(var.databases) : can(regex("^[a-z0-9-]+/[a-z0-9-]+-db$", k))])
    error_message = "Keys must look like \"orders/orders-db\" (namespace/cluster, cluster ending in -db)."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "node_pool" {
  description = "Dedicated node pool for Postgres instances."
  type = object({
    vm_size    = optional(string, "Standard_E4ds_v5")
    node_count = optional(number, 3)
  })
  default = {}

  validation {
    condition     = var.node_pool.node_count % 3 == 0
    error_message = "node_count must be a multiple of 3: one instance per zone needs the same capacity in every zone."
  }
}

variable "monitor_workspace_id" {
  description = "Azure Monitor workspace that Managed Prometheus writes to. Null skips the alert rules."
  type        = string
  default     = null
}

variable "action_group_id" {
  description = "Action group the Postgres alerts notify (pager, Teams, email)."
  type        = string
  default     = null
}
