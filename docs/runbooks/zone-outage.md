# A zone is down

Three instances, required anti-affinity on the zone, zonal LRS disks. A
lost zone therefore takes out exactly one instance per cluster.

## What happens by itself

- **The lost instance was a standby:** nothing visible. The primary keeps
  committing with the other standby (quorum `ANY 1`). The replacement pod
  stays `Pending`: its disk is in the dead zone and the anti-affinity is
  `required`. That is by design (ADR 0002).
- **The lost instance was the primary:** the operator promotes a standby
  after the primary lease expires, about 16-25 s of write pause. No
  acknowledged write is lost: every commit was on a standby already.
  Poolers follow the new primary; apps reconnect through the same service.
- **Poolers:** two pods in different zones, so one survives.

## What to check

```bash
kubectl get nodes -L topology.kubernetes.io/zone | grep -v ' Ready'
kubectl get clusters.postgresql.cnpg.io -A
kubectl cnpg status orders-db -n orders
```

Expect `PostgresStandbyMissing` (warning) per cluster. `PostgresNoPrimary`
should clear on its own within a minute; if not, see
[instance-down](instance-down.md).

## Do not

- **Do not** relax the anti-affinity to get the third instance running in
  a surviving zone. When the zone returns you would have two instances in
  one zone and a second zone failure would take both.
- **Do not** delete the Pending pod's PVC to let it start fresh elsewhere,
  unless the zone is declared lost for days. Then: delete the PVC, and the
  operator rebuilds the instance from a standby with `pg_basebackup` in a
  surviving zone, and you accept two instances in one zone until it is back.

## When the zone returns

The Pending instance starts on its old disk, catches up from WAL and the
alerts clear. Check it is streaming:

```bash
kubectl cnpg status orders-db -n orders | grep -A5 "Streaming Replication"
```

## Region loss

Not covered by zones. Backups are ZRS in the same region; restoring in
another region needs GZRS (or a copy) and a cluster there. See
[point-in-time-restore](point-in-time-restore.md) for the restore itself.
