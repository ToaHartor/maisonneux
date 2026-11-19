# docs/

Documentation for the maisonneux cluster.

## Layout

```text
docs/
├── *.md              # Operational and how-to docs (one topic per file)
├── decisions/        # Decision records (ADRs), named YYYY-MM-DD-<topic>.md
├── notes/            # Personal notes, journeys, and scratch design docs
└── snippets/         # Reusable YAML examples (copy/paste templates)
```

Conventions: general docs live at the root of this folder, decision records
in `decisions/`, personal notes and scratch in `notes/`. Component-specific
docs instead stay co-located with the component (e.g.
`kubernetes/apps/base/cilium/README.md`).

## Root files

| File                                    | Topic                                                |
| --------------------------------------- | ---------------------------------------------------- |
| `arr-database-migration.md`             | Migrating the arr stack databases to Postgres        |
| `authentik-application-provisioning.md` | Provisioning an app as an Authentik application      |
| `backup-restore.md`                     | Cluster backup/restore procedures (Velero, postgres) |
| `external-resources-config.md`          | External resources (disk pools) configuration        |
| `media-setup.md`                        | Media environment setup and prerequisites            |
| `opnsense-config.md`                    | OPNSense firewall config (BGP, k8s ports)            |
| `storage-resize.md`                     | Resizing Linstor satellite PVs (pvresize/lvresize)   |

## decisions/

Decision records in ADR form: context, decision, rationale, consequences,
watch list. Evidence (bench logs, A/B tables) stays in `notes/` and is
referenced from the record. File name: `YYYY-MM-DD-<topic>.md`.

| File                                                   | Topic                                                                                                                                                                                                    |
| ------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `2026-09-28-llm-journey.md`                            | qwen38 LLM service: vLLM as primary engine, settled 2026-09 config (MTP k=4, b12x NVFP4 GEMM, FP8 KV)                                                                                                    |
| `2026-10-27-flate-ci-wait-for-0.7.0.md`                | flate CI: wait for upstream v0.7.0 (#1027 merged, release #970 open); no repo-side fix yet                                                                                                               |
| `2026-10-27-psql-cluster-wal-replication-hardening.md` | psql-cluster: barman WAL compression bzip2→zstd, `max_slot_wal_keep_size` 128MB→1Gi, operator GUC-default gotcha (`wal_keep_size` re-injected at 512MB), soft anti-affinity kept (2+1 topology accepted) |
| `2026-10-27-sonarr-v5-hold.md`                         | Sonarr: v5 bump (PR #666) held — v5-beta native OIDC is single-user (no groups claim); keep v4 + `External`/authentik-proxy admin-group auth                                                             |
| `2026-11-19-onyx-kanidm-cutover-hold.md`                | onyx: authentik→kanidm cutover held — kanidm's discovery doc 500s httpx-oauth 0.15.1 (IndexError, upstream #346 closed unfixed); onyx stays on authentik (its kanidm client was removed from the tree the same day, see addendum); blocks the Phase 5 authentik teardown |

## notes/

Personal notes, operation logs, and scratch design docs. Not guaranteed to
be current.

| File                          | Topic                                                                    |
| ----------------------------- | ------------------------------------------------------------------------ |
| `addind-deleting-node.md`     | Scaling node count, deleting a node                                      |
| `building-internal-images.md` | Building and publishing internal container images                        |
| `central-psql-db.md`          | Central postgres database and role layout                                |
| `flux-helm-to-operator.md`    | Operation log: FluxCD Helm bootstrap → Flux operator Terraform bootstrap |
| `helm-charts-in-cluster.md`   | Notes on moving from Helmfile to GitOps-managed charts                   |
| `kubernetes-works.md`         | k8s migration roadmap and open TODOs                                     |
| `llm-journey.md`              | Full A/B evidence trail behind the qwen38 vLLM decision                  |
| `llm-setup.md`                | LLM stack setup (Onyx front/RAG)                                         |
| `nfs-mounts.md`               | NFS mounts in the cluster                                                |
| `priority-classes.md`         | Priority classes used on the cluster                                     |
| `repository-structure.md`     | Scratch design doc for the kubernetes/ GitOps layout                     |
| `upgrading-components.md`     | Upgrading components and cluster dependencies                            |

## snippets/

Copy/paste YAML templates, not deployed as-is.

| File                 | Purpose                                               |
| -------------------- | ----------------------------------------------------- |
| `gateway.yaml`       | HTTPRoute (Gateway API) snippet with templated domain |
| `ingress.yaml`       | Traefik IngressRoute snippet                          |
| `oidc-release.yaml`  | HelmRelease snippet to wire an app into OIDC          |
| `proxy-release.yaml` | HelmRelease snippet for a service proxy               |
