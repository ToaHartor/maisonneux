# Maisonneux - AI Assistant Guide

This is a **Home Kubernetes cluster monorepo** managed with GitOps (Flux, Renovate, Forgejo Actions).

## Project Context

- `project:` value for frontmatter: `maisonneux`
- `_agent-references.md` path: `06 - Projects/maisonneux/_agent-references.md`
- Related human notes: `06 - Projects/maisonneux/Hardware.md`,
  `06 - Projects/maisonneux/Backup restore.md`

## Services in scope

- TrueNAS (NAS, iSCSI)
- Proxmox / Terraform (virtualization)
- Kubernetes / Talos Linux (OS / container orchestrator)

## Conventions

- Component READMEs stay with components (e.g., `kubernetes/apps/base/cilium/README.md`)
- Secrets from outside the platform are created in the Terraform Flux bootstrap (`terraform/fluxcd/secrets.tf`) and referenced via `external-secrets`
- Apps use `HelmRelease` via Flux, rarely raw manifests
- Clusters are mostly identical except for app selections and sizing, difference is made in `kubernetes/${stage}/${cluster}` `kustomization.yaml`
- **AI instructions**: `.agents/instructions/pr-review.instructions.md` is the live system prompt for the AI PR reviewer.

### Notes

- All incident notes must include the affected VM / service name
  in the `service:` frontmatter field.
- Runbooks go in `04 - Agents/runbooks/` with the service name
  as the filename prefix (e.g., `truenas-kernel-update.md`).
- Scratch / investigation artifacts (upstream source checkouts,
  tarballs, one-off scripts, rendered baselines) go in the repo's
  gitignored `tmp/` folder (e.g. `tmp/investigation/`, `tmp/baseline`),
  never in `.tmp-*` folders at the repo root — `.gitignore` only
  covers `tmp/*`, so `.tmp-*` dirs pollute the git tree.

### Forgejo Actions (`.forgejo/workflows/`)

- `uses:` references MUST be full URLs — `uses: https://github.com/<owner>/<repo>@<sha> # v<version>`, matching the flate gate. The runner resolves short-form `owner/repo@ref` against the Forgejo instance (`data.forgejo.org`) and dies with "remote: Not found" for anything not mirrored there; github.com-referenced actions work because the runner has outbound github.com access.
- A job's `if:` / `strategy.matrix` may only reference `needs.<job>` for jobs declared in that job's own `needs` list — Forgejo rejects the whole workflow at parse time otherwise ("job X is not in the needs list of job Y").
- Matrix expressions stay plain: a single `fromJSON(outputs.x)` reference. Gitea's workflow validation rejects compound forms like `fromJSON(x) || ['fallback']` at parse time ("invalid workflow file") — put fallbacks in the producing job's shell output instead (image-prepull's extract outputs `["none"]` when no image changed, so the matrix is never empty).
- Tools in runner job pods are installed via mise (a `jdx/mise-action` setup step + `mise exec "tool@version" -- ...`), never curl-downloaded: talosctl, crane, trivy and zizmor are mise core/aqua backends and accept the bare version strings already managed by renovate.
- Inline `${{ ... }}` expansion inside `run:` blocks is a template-injection vector (the zizmor gate in `flate.yaml` audits the workflows and blocks low+ findings): pass matrix/event values through step-level `env:` instead — the runner assigns env values without shell re-expansion.

**Verifying workflow changes locally** (the pipeline-verification process, in order):

1. **Stub the external tools and run the step's shell locally** — put fake `trivy`/`curl`/`talosctl`/`crane` on `PATH` (or pre-seed their input files, e.g. a `report.json` / `scan-section.md` fixture in `tmp/investigation/`) and execute the step's `run:` block verbatim, covering every branch (findings / no findings / scan failed / missing file). This is the only way to test the glue logic, since the runner pods are deleted after the job and can't be re-inspected.
2. **zizmor gate (offline)** — `zizmor --no-online-audits --min-severity=low -- .forgejo/workflows/*.yaml` at the CI-pinned version; `--no-online-audits` is required (a Forgejo token can't authenticate to github.com, so online audits 401). Verified suppression syntax is `# zizmor: ignore[rule]` on the offending line — `ignore-line(...)` does not exist.
3. **Gitea's server-side lint** — the Workflow Lint workflow POSTs each file to `POST /api/v1/{owner}/{repo}/actions/lint`, the same parser that rejects a file at commit time; it is the only check that catches Gitea-specific expression quirks (e.g. `fromJSON(x) || [...]` in matrix fields). Locally, run it via the in-cluster API (`http://forgejo-http.services.svc.cluster.local:3000/`) or push and watch the Workflow Lint run.
4. **flate gate** — when the change touches the GitOps tree: `FLATE_OUTPUT=gitea flate test all --log-level debug --allow-missing-kinds CustomResourceDefinition --supply ./kubernetes/clusters/test/supply/kaniop-credentials.yaml` with `FLATE_PATH=./kubernetes/clusters/test`, using the CI-pinned flate and a **fresh cache dir** (a stale cache masks render regressions); the expected result is all-green except the pre-existing tolerated skips. The supply file carries placeholder copies of the in-cluster kaniop credentials secrets (`<client>-kanidm-oauth2-credentials`) so HelmReleases that `valuesFrom` them render offline - add one Secret document there per app that adopts the pattern (values stay placeholders, never real credentials).
5. **Push and observe** — check the workflow run statuses in the Forgejo UI (the jobs API of this instance 404s, so run-level status is what's available); a red gate here is the last resort, since local steps 1–4 catch nearly everything before then.

## Repository Structure

```text
maisonneux/
├── .agents/                          # AI instructions
│   └── instructions/                 # PR review system prompt, YAML sorting rules
├── .forgejo/                         # Forgejo Actions workflows & evidence providers
├── ansible/                          # Ansible playbooks (BGP peers setup)
├── dev/                              # Development stack (local development)
├── docker-compose/                   # Legacy Docker Compose stacks (pre-k8s era)
├── docs/                             # Documentation
├── helm/                             # Custom helm charts deploying specific apps
│   ├── apps/                         # Custom helm charts deployed in the Application stage
│   ├── common/                       # Custom helm charts deployed in all stages
│   ├── library/                      # Custom helm libraries used in custom helm charts
│   └── platform/                     # Custom helm charts deployed in the Platform stage
├── kubernetes/                       # Kubernetes configurations (Flux-managed)
│   ├── apps/                         # Application configs
│   │   ├── base/                     # Shared base configs
│   │   ├── production/               # Production cluster overlay (currently used)
│   │   └── staging/                  # Test cluster overlay
│   ├── clusters/                     # Flux cluster definitions
│   │   ├── production/               # Production cluster (currently used)
│   │   ├── staging/                  # Staging cluster
│   │   └── test/                     # Test overlay, used by flate/konflate for template rendering
│   ├── common/                       # Flux common components
│   │   ├── components/               # Kustomization components, common configs applied at namespace or app level
│   │   ├── patches/                  # Common patches
│   │   └── transformers/             # Kustomization transformers, applied in kustomization.yaml of namespace folders
│   ├── core/                         # Core apps configs, shares the same layout
│   ├── platform/                     # Platform apps configs
│   └── system/                       # System apps configs
├── scripts/                          # Various shell scripts
│   ├── backup/                       # Cluster backup scripts
│   ├── debug/                        # Ad-hoc debugging scripts
│   ├── make/                         # Terraform scripts used in mise tasks
│   ├── restore/                      # Restore scripts
│   └── utils/                        # Shared helpers used by make/ and CI scripts
├── terraform/                        # OpenTofu/Terraform IaC (cloud infra) (see terraform/README.md)
│   ├── fluxcd/                       # FluxCD in-cluster bootstrap
│   ├── k8s/                          # Talos VM cluster deployment on proxmox
│   └── static/                       # Static VMs providing services (TrueNAS, OPNSense, legacy VM...)
├── Makefile                          # Legacy make entrypoints for the same scripts the mise tasks run
├── renovate.json5                    # Renovate configuration
└── LICENSE

```

## Cluster Architecture

Proxmox cluster of three nodes :

- **datacenter** - Ryzen 7 5700X, 64GB RAM DDR4, 1.5TB NVME, 1.5TB SSD, 2.5GbE, hosts a TrueNAS VM (10TB mirror, 52TB raw)
- **cthugha** - 1x MS-A2 (Ryzen 9 7945HX, 64GB RAM DDR5, 1TB NVME, 10Gb SFP+)
- **cyaegha** - Ryzen 5 9600X, RTX 5060Ti 16GB VRAM x 2 (PCIe5 8x2), 32GB RAM DDR5, 1TB NVME, 10Gb Ethernet

Nodes are connected to a **MikroTik CRS305-1G-4S** with 4x10Gb SFP+ ports.

## Key Technologies

| Category   | Tool                       | Purpose                                                                    |
| ---------- | -------------------------- | -------------------------------------------------------------------------- |
| GitOps     | Flux + flux-operator       | Deploys configs from Git to k8s; Flux instance is deployed using Terraform |
| CI         | Renovate + Forgejo Actions | Dependency updates, automation                                             |
| Networking | Cilium (eBPF)              | CNI, BGP, service mesh                                                     |
| Ingress    | Traefik                    | Ingress, Gateway API controller                                            |
| TLS        | cert-manager               | TLS certificate automation                                                 |
| Secrets    | external-secrets           | Secret management                                                          |
| Storage    | Linstor + Piraeus          | Distributed storage and in-cluster volume provisioner                      |
| Backups    | Velero + Barman cloud      | PVC/secrets and postgres backups                                           |
| Images     | spegel + zot               | Local OCI mirrors                                                          |
| IaC        | opentofu                   | Terraform on k8s                                                           |
| Charts     | app-template (bjw-s)       | Common Helm chart used by most apps                                        |
| Sources    | OCIRepository              | Flux source for OCI Helm charts (preferred)                                |
| Reviews    | konflate                   | Rendered-diff evidence provider for PR reviews                             |

## Key patterns

### App structure

Each app usually has these files :

- `kustomization.yaml` - Kustomize config
- `ks.yaml` - Flux Kustomization CRD
- `helmrelease.yaml` - Helm release config
- `ocirepository.yaml` - OCI chart source
- `externalsecret.yaml` - External Secret config (if needed)

### GitOps Flow

```text
Git push → Flux source sync → Kustomization → HelmRelease → k8s resources
```

Flux bootstrap (Terraform) points to the Kustomization resources in `kubernetes/clusters/${cluster}` named `${stage}.yaml`, making Flux recursively search `kubernetes/${stage}/${cluster}` for `kustomization.yaml`. Those files may contain additional patches to adapt the base configs to the cluster. They point to the base stage configs `kubernetes/${stage}/base/${namespace}/${app}` for each namespace containing apps to be deployed in this stage.

At the base of the base namespace config folder can be found a `namespace.yaml` file defining a Namespace resource, and a `kustomization.yaml` file referencing common components for the namespace `kubernetes/common/components`, the `transformers/` folder importing common transformers from `kubernetes/common/transformers` and `ks.yaml` files in each app folder of the namespace.

This `ks.yaml` file references each folder found in the app folder (usually only an `app` folder), which contains a `kustomization.yaml` referencing all files in the folder (`helmrelease.yaml`, `ocirepository.yaml`...).

Each stage depends on another one (`system -> platform -> core -> apps`) via `spec.dependsOn` field.

### Components

Components are reusable Kustomize configurations in `kubernetes/common/components/` that:

- Common templates adapted to the cluster (app database, S3 bucket, HTTPRoute, Authentik application, generated secrets)
- Inject namespace-specific settings (e.g., resource quotas, network policies)
- Are referenced in per-namespace `kustomization.yaml` files (`clustersecretstore`, `traefik-middlewares`)
- Are referenced in per-app `ks.yaml` files

### Template Variables

- HelmRelease values use `${VAR}` syntax for dynamic injection (e.g., `${APP}`, `${DOMAIN_WEBSECURE}`).
- Two categories of variables : app-level defined in `ks.yaml` in uppercase, and cluster-level defined in `kubernetes/clusters/${cluster}` FluxCD Kustomization in lowercase. Full variable list is defined in the `general-config` ConfigMap created by Terraform FluxCD bootstrap in `terraform/fluxcd/configmaps.tf` (mirrored for flate rendering in `kubernetes/clusters/test/config/config.yaml`).
- Substitution happens in two passes : the app's `ks.yaml` `postBuild.substitute` (kustomize) first, then the stage Kustomization's `postBuild.substituteFrom` on the `general-config` ConfigMap (Flux). An app that consumes a cluster-level variable must declare it in its `ks.yaml` `postBuild.substitute` as `VAR: ${VAR}` under the `# inherited variables` comment (e.g., `environment: ${environment}`, `minio_url: ${minio_url}`, `fastdata_storage: ${fastdata_storage}`), so its placeholder survives pass 1 and is resolved in pass 2.
- `fastdata_storage` holds the cluster's fast/durable StorageClass (`linstor-datastore`). Use `${fastdata_storage}` (or `${fastdata_storage}-ha` for high-availability PVCs) in `storageClass`/`storageClassName` values instead of hard-coding a storage class.

## Common Operations

- **Add app**: Create in `kubernetes/apps/${cluster}/` with kustomization + HelmRelease
- **Update app**: Merge renovate PR or manually edit and push
- **Troubleshoot**: Check `flux get all -n <namespace>`, `kubectl get events --sort-by=.lastTimestamp`
- **Selectively save/restore a PVC**: the Velero global schedule backs up any PVC labeled `homelab/backup-resource: "true"` (its `includedResources` covers `persistentvolumeclaim` + `snapshotVolumes`), so labeling a PVC is all it takes to put it under nightly backup. To restore *that one PVC* (not the whole cluster), `scripts/restore/restore_cluster.sh` scales the workload down, deletes the PVC, and runs `velero restore create --restore-volumes -l "app.kubernetes.io/name=<appname>"` — which means the PVC must also carry the `app.kubernetes.io/name` label (Helm charts add it automatically; operator-managed PVCs, e.g. kaniop's, need it set on the `volumeClaimTemplate` so the controller stamps it). Then add one entry to the script's `DEPLOYMENTS` array: `"<workload>, <namespace>, <pvc1>|<pvc2>, <appname>"`. Caveat for operator-managed StatefulSets: the operator re-scales and the STS controller auto-recreates the deleted PVC, so on the staged path re-delete the PVC if the restore reports "already exists" (the default path's `--existing-resource-policy update` handles it). Example: kanidm's state is the single PVC `kanidm-data-0` in `auth-system` (STS `kanidm-default`, template-named `kanidm-data`; its S3 backup is intentionally not used — kaniop's subsystem is experimental upstream, Velero is the DR layer)
- **Scripts**: `scripts/` contains operational scripts. See `scripts/README.md` for the full list and usage.
- **Task operations**: The repo is driven by mise. Run `mise tasks` to see all commands. Common tasks:
  - `mise run venv` — install Python dependencies (alias `v`)
  - `mise run context <environment>` — switch Kubernetes context (alias `ctx`; `staging` or `production`)
  - `mise run backup <environment>` — backup a target cluster
  - `mise run restore <environment>` — restore a target cluster
  - `mise run terraform <action> <workspace>` — Terraform actions (`init`, `plan`, `apply`, `deploy`, `destroy`, `output`) on a workspace (`static`, `k8s-production`, `k8s-staging`, `fluxcd-production`, `fluxcd-staging`)
  - `mise run upgrade providers production` — upgrade Terraform providers (upgrades all workspaces; the environment argument is unused for this target)
  - `mise run upgrade k8s <environment>` — upgrade Kubernetes version
  - `mise run upgrade talos <environment>` — upgrade Talos version
  - `mise run krr <environment>` — run Kubernetes Resource Recommendations on a target cluster
  - `mise run renovate` — run Renovate on local git repository (`--dry` flag previews without creating PRs)
  - `mise run generate-uuid` — generate a UUIDv4 for authentik groups with python (alias `uuid`)
  - `mise run kanidm [production|staging]` — interactive kanidm CLI against the in-cluster IdP: port-forwards `auth-system/kanidm` to localhost, auto-logs in via the cached token (first run prints the idm_admin password; alias `kanidm`)
  - `mise run devenv start / mise run devenv stop` — start/stop the development stack (local forgejo, zot...)
- **Tool management**: `mise.toml` manages required tools (e.g. `flate`, `talosctl`). Run `mise install` to set up the environment.
- **Validate locally**: Run `flate` before pushing GitOps changes:

  ```bash
  # Test Kustomizations + HelmReleases for a cluster
  # Always use "test" cluster
  flate test all --path ./kubernetes/clusters/test

  # Diff against a baseline (e.g., localdev branch)
  git worktree add --detach ./tmp/baseline origin/localdev
  flate diff ks --path ./kubernetes/clusters/test --path-orig ./tmp/baseline/kubernetes/clusters/test
  flate diff hr --path ./kubernetes/clusters/test --path-orig ./tmp/baseline/kubernetes/clusters/test
  git worktree remove ./tmp/baseline --force
  ```

- Kubernetes access: kubectl is routed via host-IPC. Available read verbs:
  get, describe, logs. Mutating verbs require explicit approval.

## Documentation

- `docs/` — main docs, indexed by `docs/README.md` (per-folder and per-file details)
- Snippets: reusable YAML examples in `docs/snippets/`
- Component docs: README files co-located with components
- Terraform docs: `terraform/README.md`
- Scripts docs: `scripts/README.md`
- Personal notes: `docs/notes/`
- Decisions docs: `docs/decisions/` (decision records, named `YYYY-MM-DD-<topic>.md`, e.g. `2026-09-28-llm-journey.md`)

## Adding Documentation

When adding architecture or operational docs, consider:

1. Put general docs in `docs/`
2. Keep component-specific docs with the component
3. Personal notes go in `docs/notes/`

## PR Review Standards

When reviewing Renovate PRs, enforce these criteria. Reviews may include konflate rendered-diff evidence (cluster impact, data-loss cautions, image changes). Treat blocker-level findings as high-priority signals.

### HelmRelease Requirements

- All applications MUST use `HelmRelease` via Flux, not raw manifests. In `${app}/resource/` folders, raw manifests are allowed.
- HelmReleases MUST use in priority `spec.chartRef` pointing to an `OCIRepository` with a pinned `ref.tag` and the associated `ref.digest`. Some applications (`llmkube`, `onyx`, `zot`, `cert-manager-webhook-ovh`, `snapshot-controller`) still use the legacy `spec.chart` pattern.
- Every app defines its own per-app `OCIRepository` in a dedicated `ocirepository.yaml` alongside the `HelmRelease`, named after the app, with `./ocirepository.yaml` listed in the app's `kustomization.yaml`. Do not put the `OCIRepository` inline in `helmrelease.yaml`, and do not rely on a shared/injected `OCIRepository`.
- **Inline Values**: Use `spec.values` for application configuration
- **Reconciliation**: Must include `spec.interval`
- **CRD Handling**: Include `crds: CreateReplace` in both `install` and `upgrade` sections
- **Resources**: Define requests/limits for production workloads (except CPU limits), not a hard requirement
- `valuesFrom` should reference ConfigMaps/Secrets, not inline values

### Namespace Convention

- `metadata.namespace` is **never** set inline on `HelmRelease` or `Kustomization` resources — this is intentional, not a violation
- The namespace is injected at build time by kustomize's `namespace:` directive in the per-app `kustomization.yaml` (e.g., `namespace: llm`)
- For Flux `Kustomization` resources, `spec.targetNamespace` is propagated automatically via the replacement transformer at `kubernetes/common/transformers/namespacetransformer.yaml`
- Reviewers MUST NOT flag missing `metadata.namespace` on these resources as an issue

### Secret Management Rules

- **NEVER** commit plain-text secrets or credentials in Git
- All imported secrets MUST be set in FluxCD terraform bootstrap, which creates kubernetes secrets prefixed by `external-` in the `external-secrets` namespace. They can be sourced by `external-secrets` resources in other namespaces using the `external-secrets` `ClusterSecretStore`.
- If a PR introduces a new secret, verify it's external-secrets backed

### Security Context Baseline

- Deployments should default to `runAsNonRoot: true`, `readOnlyRootFilesystem: true` (unless app requires writes), and `capabilities.drop: ["ALL"]`.
- Exceptions must be justified in comments (e.g., prisma init writes).
- Reviewers should request changes if privileged contexts are introduced without justification.

### Image & Digest Policy

- Prefer `@sha256:` digests over version tags for reproducibility (container images only)
- OCI artifacts (e.g., Helm charts pulled via `OCIRepository`) are exempt: pin by tag/version, since they don't support SHA-tag references the same way container images do
- For tag-only updates, verify OCI metadata (revision/source/created)
- If revision changes between digests, ensure it's intentional
- Reject updates from untrusted registries (must be allowlisted)
- Preferred registries: GHCR.io, registry.k8s.io, Docker Hub (fallback)
- Avoid Docker Hub for critical infrastructure components

### Breaking Change Detection

Always `request_changes` if:

- API version changes (e.g., `apiVersion: apps/v1beta1` → `apps/v1`)
- Deprecated field usage introduced
- Major version bumps without justification
- CRD changes or custom resource modifications
- Network policy or security context relaxations

### Required Evidence for Approval

Before approving, verify:

1. Release notes/changelog mention the upgrade
2. GitHub compare shows expected changes
3. Version aligns with what Renovate reported
4. No breaking changes identified in release notes
5. Security advisories don't apply to this version

For Helm chart and container image upgrades, you **must** use tool requests (e.g., `gh_api`) to fetch release notes, changelogs, and upstream metadata from the source repository. Do not rely on the PR description alone — verify against the actual upstream release.

### Kubernetes ↔ Talos compatibility

This cluster runs on **Talos Linux**, which pins the node OS and the kubelet together. The deployed Talos version is the default value of the terraform variable `talos_version` inside `terraform/k8s/nodes/variables.tf`. When a PR bumps the Kubernetes version (the kubelet image, a `KubernetesUpgrade` resource, or the `kubernetes` Renovate group), you MUST:

1. Read the deployed Talos version from `terraform/k8s/nodes/variables.tf`.
2. Confirm the new Kubernetes version is supported on that Talos release against Talos's published support matrix — search the web for "talos <version> kubernetes support matrix" (the docs live at `docs.siderolabs.com`; the old `talos.dev` matrix URLs 404) and fetch it.
3. Cite the matrix in the review. Do not approve a Kubernetes bump on "patch release" reasoning without confirming Talos supports it — an unchecked matrix is an Unknown, not an approval.

_Flux automatically reconciles changes once the PR is merged._

## Agent skills

### Issue tracker

Issues are tracked in Forgejo Issues on the self-hosted instance the `forgejo` git remote points to (Forgejo 15 LTS), read/written via the REST API with `FORGEJO_TOKEN` or the Web UI; the instance host is resolved from the git remote, never hard-coded in this tree. The forgejo MCP is not supported on this v15 LTS instance. See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context: `GLOSSARY.md` at the repo root (to be created), decision records (ADRs) in the existing `docs/decisions/` tree. See `docs/agents/domain.md`.
