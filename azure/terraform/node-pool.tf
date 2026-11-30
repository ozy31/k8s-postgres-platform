# Postgres gets its own pool:
#  - the taint keeps every other workload off it, so a noisy batch job
#    cannot steal memory from shared_buffers or IOPS from the disks;
#  - memory-optimised VMs (E-series) with local temp disk;
#  - fixed size, no cluster autoscaler: the autoscaler scales down by
#    draining nodes, and draining a node with a primary on it is a
#    switchover we want to schedule, not have happen at 03:00;
#  - max_surge 1: during a node image or version upgrade one extra node
#    comes up and nodes are replaced one at a time, so at most one
#    instance is moving at any moment (the PDB enforces the same).
resource "azurerm_kubernetes_cluster_node_pool" "postgres" {
  name                  = "postgres"
  kubernetes_cluster_id = var.cluster_id
  mode                  = "User"
  vm_size               = var.node_pool.vm_size
  node_count            = var.node_pool.node_count
  auto_scaling_enabled  = false
  zones                 = ["1", "2", "3"]
  vnet_subnet_id        = var.node_subnet_id
  os_disk_type          = "Ephemeral"
  os_sku                = "AzureLinux"

  node_labels = {
    "workload" = "postgres"
  }
  node_taints = ["workload=postgres:NoSchedule"]

  upgrade_settings {
    max_surge                     = "1"
    drain_timeout_in_minutes      = 30
    node_soak_duration_in_minutes = 5
  }

  tags = var.tags
}
