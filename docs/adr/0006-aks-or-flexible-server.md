# 0006: On Azure, CloudNativePG on AKS or Flexible Server?

**Status:** accepted

ADR 0001 chose CloudNativePG for databases that live on the platform. On
Azure the managed alternative is Azure Database for PostgreSQL Flexible
Server, and the choice is made per database, not once for everything.

## Default: Flexible Server

A team gets Flexible Server unless one of the reasons below applies. It
removes the work this repo exists to do: patching, failover, backups and
PITR, storage growth, major upgrades are the service's job, and the on-call
for the database engine is Microsoft's.

Zone-redundant HA, private access (VNet integration or private endpoint),
Entra authentication and PgBouncer are all built in.

## CloudNativePG on AKS when

- **The database is part of the application's lifecycle.** Preview
  environments, per-tenant databases, test clusters restored from
  production backups: created and deleted from git many times a day.
  Minutes per Flexible Server create, and a bill per instance, do not fit.
- **Many small databases.** Dozens of databases at 1-2 vCPU each cost far
  less as pods on a shared, tainted node pool than as separate servers.
- **Extensions or versions the service does not offer**, or a Postgres
  setting the service does not expose.
- **The same manifests on AKS, EKS and on-prem** are a requirement.

## What we take on with CloudNativePG

Everything the service would do, which is why the repo has them:

| Concern | Here |
|---|---|
| Failover | operator, measured in `tests/e2e/04-failover.sh` |
| Backups and PITR | Barman Cloud to private, keyless Blob (`azure/terraform`), restore tested in CI |
| Upgrades | minor by switchover, major tested in `06-major-upgrade.sh` |
| Node and AKS upgrades | [runbook](../runbooks/aks-node-upgrade.md) |
| Zone loss | [runbook](../runbooks/zone-outage.md) |
| Alerting | 12 rules, promtool-tested, also deployed as Azure rule groups |
| On-call | the platform team, for the engine; the app team for queries and schema |

## Consequences

- Every new database request starts with "why not Flexible Server?". The
  answer is written in the team's tenant file.
- Moving a database between the two is a migration (logical replication),
  not a setting. Choose with that in mind.
