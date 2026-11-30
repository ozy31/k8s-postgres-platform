# AKS version or node image upgrade with Postgres on the cluster

An AKS upgrade replaces every node. For stateless pods that is a rolling
restart; for Postgres each drained node is a primary or a standby moving,
and its disk has to follow it into the same zone. Done in this order it
costs one planned switchover per cluster, about 10 s of write pause.

## Before

1. **All clusters healthy.** No upgrade while a cluster is degraded:
   ```bash
   kubectl get clusters.postgresql.cnpg.io -A
   kubectl cnpg status orders-db -n orders
   ```
   Every cluster `Cluster in healthy state`, three instances, two
   streaming standbys.
2. **A recent base backup** (last night's is enough) and WAL archiving
   working: `PostgresBackupTooOld` and `PostgresWALArchivingStuck` quiet.
3. **Quota for the surge node.** `max_surge = 1` on the postgres pool needs
   one extra E-series VM in the region. No quota means the upgrade stalls
   at the first node.
4. **PDBs.** CNPG keeps one PDB that allows one instance down at a time.
   That is what makes the drain safe; do not delete it to "unstick" an
   upgrade. If a drain waits on it, a cluster is already short of an
   instance: fix that first.

## Order

1. **Control plane first**, then the system pool, then application pools:
   ```bash
   az aks upgrade -g <rg> -n <cluster> --control-plane-only -k <version>
   az aks nodepool upgrade -g <rg> --cluster-name <cluster> -n system -k <version>
   ```
2. **The postgres pool last**, when everything else is known good, in a
   quiet hour:
   ```bash
   az aks nodepool upgrade -g <rg> --cluster-name <cluster> -n postgres -k <version>
   ```

## What happens on the postgres pool

For each node: a surge node comes up, the old node is cordoned and
drained. A standby on it is simply evicted and recreated on the new node
(same zone, same disk, re-attached). The **primary** has its own PDB that
does not allow evicting it, so the drain cannot simply kill it: the
primary has to move by switchover first. Do not leave that to chance;
promote a standby on an already-upgraded node before the pool upgrade
reaches the primary's node:

```bash
kubectl cnpg promote orders-db orders-db-2 -n orders
```

## Watch

```bash
kubectl get nodes -l workload=postgres -L topology.kubernetes.io/zone -w
kubectl cnpg status orders-db -n orders
```

## Stuck

| Symptom | Cause | Fix |
|---|---|---|
| Node stays `SchedulingDisabled`, drain retries | PDB: the cluster is already missing an instance | find the missing instance (Pending? disk attach?) and fix it; never delete the PDB |
| New pod `Pending`, "volume node affinity conflict" | the surge node is in a different zone from the disk | wait: the next surge node rotates zones. If it persists, check the zone has quota |
| Upgrade fails, "quota exceeded" | no room for the surge VM | raise quota, or `max_surge` stays 1 and another pool is scaled down temporarily |
| Drain waits on the primary pod only | primary PDB: the primary must move by switchover | `kubectl cnpg promote` to a standby on an upgraded node, the drain then continues |
| `drain_timeout` reached | a pod with no PDB headroom | the upgrade stops (it does not force). Fix, then rerun the same command |

A failed node pool upgrade is resumed by running the same command again;
nodes already upgraded are skipped.
