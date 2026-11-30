# Backups and WAL archiving

PITR is only as good as the last archived WAL segment. Archiving stuck is
critical; an old base backup is a warning (WAL still covers it, but restores
get slower and retention may be at risk).

## Triage

```bash
kubectl cnpg status orders-db -n orders                 # "Continuous Backup status"
kubectl -n orders get backup --sort-by=.metadata.creationTimestamp | tail
kubectl -n orders logs <primary> -c plugin-barman-cloud --tail=100
kubectl -n orders get objectstore orders-db-backups -o yaml   # status: first recoverability point
```

## Common causes

| Symptom in the sidecar log | Cause | Fix |
|---|---|---|
| `AccessDenied` / `AuthorizationPermissionMismatch` | identity lost its role, or federated credential subject wrong | AKS: `Storage Blob Data Contributor` on the container, subject `system:serviceaccount:orders:orders-db`. EKS: Pod Identity association for `orders/orders-db` |
| `NoSuchBucket` / `ContainerNotFound` | bucket/container deleted or renamed | recreate; then take a new base backup |
| timeouts | egress blocked (NetworkPolicy, firewall, private endpoint DNS) | test from the pod: `kubectl exec <primary> -c postgres -- curl -sI <endpoint>` |
| `requested plugin is not available` on a Backup | Backup created before the sidecar was running (first deploy) | ignore if later backups complete; `kubectl -n orders delete backup <name>` |

After fixing, force a segment switch and confirm it is archived:

```bash
kubectl cnpg psql orders-db -n orders -- -c "select pg_switch_wal()"
kubectl cnpg psql orders-db -n orders -- -c "select last_archived_wal, last_failed_wal from pg_stat_archiver"
kubectl cnpg backup orders-db -n orders --method plugin --plugin-name barman-cloud.cloudnative-pg.io
```

WAL that could not be archived stays in `pg_wal` on the primary, so a long
outage also fills the WAL volume: watch `PostgresVolumeFillingUp`.

## On AKS: Blob through workload identity

The sidecar's error says which link of the chain is broken. Read it first:

```bash
kubectl -n orders logs orders-db-1 -c plugin-barman-cloud --tail=50
```

| Error | Broken link | Check |
|---|---|---|
| `AADSTS700211` / `AADSTS70021` (no matching federated identity) | token exchange: issuer or subject does not match | federated credential subject is `system:serviceaccount:orders:orders-db` and the issuer is this cluster's OIDC URL (`az aks show --query oidcIssuerProfile.issuerUrl`). A rebuilt cluster has a new issuer |
| `DefaultAzureCredential failed`, no token file | the webhook did not inject the token | pod label `azure.workload.identity/use: "true"` (inherited from the Cluster) and SA annotation `azure.workload.identity/client-id`; pods created before the label need a restart |
| `403 AuthorizationPermissionMismatch` | Azure RBAC | identity has **Storage Blob Data Contributor** on the container (a data-plane role; Contributor is not enough). New role assignments take a few minutes |
| `403 AuthorizationFailure` / `This request is not authorized to perform this operation` | network rules | the name resolves to the private endpoint IP from a pod: `kubectl run -it --rm dns --image=busybox:1.37 --restart=Never -- nslookup <account>.blob.core.windows.net`. A public IP means the private DNS zone is not linked to the cluster VNet |
| timeout, no HTTP status | network path | NSG or firewall between the node subnet and the private endpoint subnet; NetworkPolicy egress for the instance pods |

Each row is a different team's fix (identity, RBAC, network), so finding
the row before escalating saves the hand-offs.
