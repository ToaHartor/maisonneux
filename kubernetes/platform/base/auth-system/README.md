# auth-system — Kanidm IdP (kaniop + kanidm)

Kanidm replaces authentik as the OIDC IdP. This tree deploys the
kaniop operator and the Kanidm instance; the per-app forward-auth
gates live in each app's tree (one file per client, see "Gate layout").

The tree is included in the platform trees of **both** production
and staging: each cluster gets its own operator, IdP and session
data (staging's domain is `auth.staging.<main_domain>` via the
cluster-level `main_domain` variable, so the two instances never
collide). The gate Kustomizations in the shared app trees carry
`dependsOn: kaniop (auth-system)` so their first apply never races
the operator/CRD install.

## Layout

| Path | What |
|---|---|
| `kaniop/` | kaniop operator (HelmRelease + OCIRepository), digest-pinned |
| `kanidm/app/kanidm.yaml` | Kanidm CR: image pinned by digest, 1 replica, 1Gi RWO on `${fastdata_storage}`, gateway parentRef to `traefik-gateway` (ingress), backend TLS via self-signed CA chain |
| `kanidm/app/certificate.yaml` | CA chain: `kanidm-ca` (10y, `homelab-issuer`) → `kanidm-ca-issuer` → `kanidm-tls` leaf (360d). kanidm mandates end-to-end backend TLS |
| `kanidm/app/group-media-admins.yaml` | the `media-admins` grant group - admin tier of the media stack (CLI-managed, see "Membership model") |
| `kanidm/app/group-media-viewers.yaml` | the `media-viewers` grant group - viewer tier: jellyfin now, seerr when it is gated (CLI-managed) |
| app trees | `kubernetes/apps/base/media/<app>/app/oauth2-client.yaml` and `kubernetes/apps/base/services/{cyberchef,bentopdf}/app/oauth2-client.yaml`: one file per client — `KanidmOAuth2Client` + co-located `<app>-users` group + `kanidm-oidc-<app>` middleware + `chain-oidc-<app>` |
| `kubernetes/apps/base/media/media-oidc-secret-key.yaml` | shared 32-char session key for the 7 media gates (namespace-level build; the `secret/key` component is occupied by each media app's API key). cyberchef/bentopdf use per-app keys via the `secret/key` component in their ks.yaml |

## Gate layout (why a middleware per app)

One middleware = one OAuth2 client = one gate: the middleware encodes
the client's OIDC endpoint (`/oauth2/openid/<client>`), credentials,
the `assertClaims` group that opens it, and a distinct
`CookieNamePrefix` (the cookie is bound to one client). Per-app access
control therefore requires per-app clients, and the namespace
constraints pin each middleware next to its client:

- kaniop emits `<client>-kanidm-oauth2-credentials` into **the client
  CR's namespace** (no override field).
- Traefik resolves `urn:k8s:secret:<name>:<key>` **in the
  middleware's own namespace only** (the cross-namespace 4-part form
  was never merged upstream).

The media stack has a two-tier grant model (flat model, decision
2026-11-19). The two media-wide groups are the ONLY media roles -
the per-app `jellyfin-viewers` / `jellyfin-admins` tier groups were
dropped (they briefly existed as jellyfin's own tiers, equivalent to
the media-wide groups via one-time CLI nests; the collapse makes the
nests moot):

- `media-admins` is the admin-tier group: every *arr/downloader gate
  - the client's scopeMap and the middleware's `assertClaims` -
  references it directly, so one membership opens all 7, AND the
  jellyfin admin role: the jellyfin client's scopeMap carries an
  entry for it too (the login gate), and the jellyfin-sso plugin's
  Admin Roles setting matches its SPN (one-time UI step, PVC-stored
  mapping). One grant = the full stack: jellyfin with the admin
  role AND all 7 *arr/downloader gates. (The old per-app `<app>-users`
  gate groups are gone: kaniop-managed, so CLI human grants into
  them were wiped on reconcile - the direct reference is the only
  grant path that ever worked.)
- `media-viewers` is the viewer-tier group: the jellyfin client's
  scopeMap lists it (the login gate) and the jellyfin-sso plugin's
  Roles setting matches its SPN (one-time UI step - the plugin
  mapping is PVC-stored, not GitOps). seerr will reference it the
  same way once its forward-auth gate exists.

Per-app granularity for the 7 *arr/downloader apps is intentionally
NOT provided: `media-admins` grants the whole stack, by design. The
old escape hatch (nest a new CLI group into `media-suite`) died with
the rename; jellyfin per-app tiers are gone with the collapse to the
media-wide groups.

## Admin bootstrap

You do not create the admin account; kaniop does:

- On first Kanidm initialization kaniop runs account recovery on the
  built-in `admin` (superuser) and `idm_admin` (domain admin)
  accounts and stores the generated credentials in
  **`auth-system/kanidm-admin-passwords`**
  (`ADMIN_USERNAME`/`ADMIN_PASSWORD`/`IDM_ADMIN_USERNAME`/
  `IDM_ADMIN_PASSWORD`). The Kanidm CR's `Initialized=True` condition
  means "init + admin credentials done".
- kaniop uses those credentials itself to reconcile every identity CR
  — no manual admin login is needed anywhere in the GitOps flow.
- **Never** run `kanidmd recover-account admin|idm_admin` manually:
  recovery rotates the password and makes kaniop's stored credentials
  stale, so identity-resource reconciliation starts failing with
  `AuthenticationFailed`. Remedy: `kubectl delete secret
  kanidm-admin-passwords -n auth-system` and kaniop re-bootstraps.
- For your own laptop CLI account: create a `KanidmPersonAccount` in
  this tree (kaniop creates the person and delivers the one-time
  credential via K8s Events on the CR by default). Grant privileges
  either by adding the person to kanidm's `idm_admins` group (full
  domain admin) or to a least-priv group carrying the ACPs
  `idm_acp_people_manage` + `idm_acp_group_manage` (+
  `idm_acp_oauth2_manage` to manage clients from the CLI).

## Membership model — who lives where

| Group | Managed by | Add members how |
|---|---|---|
| `media-admins` (all 7 *arr/downloader media gates + jellyfin admin role, via the jellyfin client's scopeMap entry) | **CLI** (no `members` in the CR) | `kanidm group add-members media-admins <user>` - permanent, kaniop never touches it |
| `media-viewers` (jellyfin login gate + viewer role; seerr when gated) | **CLI** (no `members` in the CR) | `kanidm group add-members media-viewers <user>` - the jellyfin-sso plugin's Roles list must carry the `media-viewers@` SPN (one-time UI step) |
| `open-tools` (cyberchef + bentopdf gates) | **CLI** (no `members` in the CR) | `kanidm group add-members open-tools <user>` - grant for EVERY new kanidm person at onboarding (open-apps model: every kanidm user may use them; kanidm has no all-users scope grant, so "everyone" is expressed as "everyone in this group") |
| per-tier grant groups (`grafana-viewers/-admins/-editors`, `litellm-users/-admins`, `forgejo-users/-admins/-restricted`, `renovate-admins`) | **CLI** (no `members` in the CR) | `kanidm group add-members <group> <user>` - opening a tier group also opens the login (its scopeMap entry) |
| single-tier `<app>-users` groups (`hermes`, `immich`, `karakeep`, `outline`, `papra`, `wakapi`) | **CLI** (no `members` in the CR) | `kanidm group add-members <app>-users <user>` |

**The tree declares no kaniop-managed group at all** (the flat model,
2026-11-19): every KanidmGroup in git carries no `members` field,
kaniop owns the group objects and the CLI owns all membership. This
is deliberate, and the warning below explains why:

**Warning (verified in kaniop source, `libs/group` + `libs/k8s-util`):**
for kaniop-managed groups (any KanidmGroup that declares a `members:`
list), kaniop observes the actual kanidm membership on every reconcile
(~60s) and compares it to the CR's `members:` list with **set
equality**; on any mismatch it re-sets the exact spec list (SET
semantics). A CLI addition to such a group is therefore **removed on
the next reconcile** - and the group can never be a human grant
target. If a new CR ever re-introduces a `members:` list, that group
is wiring only (group-in-group nesting); all human-facing grants
keep happening in CLI-managed groups.

## New app: OAuth2 client + access groups (Phase 4 recipe)

For a native-OIDC app (the app runs its own openid-connect login), the
access model is: **one `KanidmOAuth2Client` in the app's own tree**
(kaniop emits the credentials secret there), a **mandatory scopeMap**
that gates the login at the IdP, and **CLI-managed grant groups**. The
scopeMap *is* the gate: one entry per grant group, kanidm unions the
entries over every group the user is (transitively) a member of -
flat model, no kaniop-managed base group (a `members:` list is
reconciled to set equality and can never hold CLI human grants, see
the Membership model above). The role is decided app-side (groups-
claim SPNs - `grafana` via `role_attribute_path`, `jellyfin` via the
plugin's Roles settings, `forgejo` via a claimMap value) - the IdP
only admits or denies.

1. **Client** — `oauth2-client.yaml` in the app's `app/` folder
   (listed in its `kustomization.yaml`; `ks.yaml` gains
   `dependsOn: kaniop` (auth-system) + the inherited `${auth_subdomain}`
   variable). Fields: `kanidmRef: kanidm` (namespace auth-system),
   `displayname`, `origin`/`redirectUrl` on the **app's own SUBDOMAIN**
   (`${SUBDOMAIN}.${DOMAIN_WEBSECURE}`), `preferShortUsername`,
   `disableConsentPrompt`, `strictRedirectUrl`. Add
   `allowInsecureClientDisablePkce: true` when the app's OIDC client
   sends no `code_challenge` (kanidm enforces PKCE for confidential
   clients by default; without it the authorize step dies and the kanidm
   UI shows the unrecoverable "InvalidState" page — see the pod log
   under the Operation ID).
2. **scopeMap (mandatory)** — a client with *zero* scopeMap entries
   admits *no one* (`available_scopes` is the union over the user's
   groups; empty set → every authorize is AccessDenied). One entry
   per grant group — always include `openid`, add `groups` only when
   the app consumes the groups claim:
   `scopeMap: [{group: <app>-viewers, scopes: [openid, profile, email]},
   {group: <app>-admins, scopes: [openid, profile, email]}]`.
3. **Grant groups — all CLI-managed** (no `members` field, no
   nesting, no kaniop-managed groups; kaniop owns the group objects,
   the CLI owns membership):
   - *Single access level*: one `<app>-users` group; grant:
     `kanidm group add-members <app>-users <user>` (the live examples:
     `hermes`, `immich`, `karakeep`, `outline`, `papra`,
     `wakapi`).
   - *Multiple permission levels*: one `<app>-<tier>` group per tier,
     each with its own scopeMap entry (e.g. `<app>-viewers` as the
     default tier, `<app>-admins` for admins). Grant:
     `kanidm group add-members <app>-<tier> <user>`; the role is
     computed app-side from the groups-claim SPNs
     (`<tier>@<kanidm domain>`, case-sensitive where the app matches
     exact strings). Live examples: `grafana` (viewers/editors/
     admins), `jellyfin` (viewers/admins), `litellm` (internal/
     admins), `forgejo` (users/admins/restricted, plus a claimMap
     value per tier). A shared grant group can back many apps:
     `media-admins` (admin tier - the 7 *arr/downloader gate
     scopeMaps/assertClaims plus the jellyfin admin role via the
     jellyfin client's scopeMap entry), `media-viewers` (viewer
     tier - the jellyfin scopeMap entry + plugin Roles, seerr when
     it is gated), and `open-tools` is referenced by the cyberchef
     + bentopdf gates (open-apps model: granted to every kanidm user
     at onboarding).
4. **Credentials** — kaniop emits `<client-name>-kanidm-oauth2-credentials`
   (keys `CLIENT_ID`/`CLIENT_SECRET`, uppercase) in the app's namespace.
   Apps consuming it via **HR-level `valuesFrom`** need a placeholder
   Secret in `kubernetes/clusters/test/supply/kaniop-credentials.yaml`
   (the flate `--supply` fixture); env `secretKeyRef` or URN strings in
   chart values are invisible to flate and need no entry.
5. **Verify** — `kubectl get kanidmoauth2client kanidmgroup -n <ns>`
   (READY), the credentials secret exists, then watch the kanidm pod
   log for the first authorize (a `No PKCE code challenge` line means
   the opt-out from step 1 is missing), and confirm a granted user
   logs in while an ungranted one gets the kanidm AccessDenied page
   (gate working) — plus the app-side checks from the pre-flight list
   (ES256 pin, user-table keying).

## User management without GitOps

Users never need git access. All user management happens from the
laptop CLI - the mise task opens a session with the kanidm CLI
**already logged in as `idm_admin`**, so day-to-day you just run the
subcommands: the task port-forwards the in-cluster service and does
the non-interactive login from the `kanidm-admin-passwords` secret
every start (the token cache persists across runs, so expired
sessions never surface; `kanidm login` stays as the in-session
manual fallback):

```sh
mise run kanidm                         # current kubectl context
mise run kanidm staging                 # switch context first
```

Inside the session the CLI is preconfigured (URL, admin account, CA
anchor), so no `-H` / `-D` / login needed:

```sh
# in the mise session:
kanidm person create <name> "<Display Name>"
kanidm person credential create-reset-token <name>  # one-time onboarding link
kanidm group add-members media-admins <name>     # *arr/downloader stack (+ jellyfin admin tier)
kanidm group add-members media-viewers <name>    # jellyfin viewer tier (seerr when gated)
kanidm group add-members open-tools <name>       # open apps (cyberchef, bentopdf) - every new person
```

How the task works: it wraps the tools image (tag must match the
server tag - client and server share an API version; mismatches are
rejected) behind a `kubectl port-forward`, pinning the IdP's FQDN
(Kanidm `spec.domain`) to 127.0.0.1 in the container's /etc/hosts so
the connection is made as `https://<domain>:8443` and the certificate
SAN matches without any hostname-verification skip (the CLI's
`KANIDM_SKIP_HOSTNAME_VERIFICATION` is unusable: the underlying
reqwest builder only accepts disabled hostname verification in
tls_certs_only mode, which the 1.11.2 CLI never enables), then
trusts the self-signed `kanidm-ca` secret as the CA anchor.

Fallback - manual invocation via the public domain instead (no
port-forward; global flags `-H/--url (KANIDM_URL)`, `-D/--name
(KANIDM_NAME)`):

```sh
podman run -it --rm kanidm/tools:1.11.2

# one-time auth as the domain admin (token is cached for the session)
kanidm -H https://auth.<domain> -D idm_admin login

# then the same subcommands as in the mise session above, each
# prefixed with -H https://auth.<domain>
```

- Onboarding alternative: kanidm 1.12 account self-signup (users
  create their own account) is not available on the pinned 1.11.2
  server — kaniop 0.22.1's version gate rejects 1.12.x. The one-time
  reset-token link above is the onboarding path until both pins move
  together.
- Users self-serve password/TOTP/passkey/backup codes in the kanidm
  WebUI; administration stays on the CLI/REST API
  (`POST /v1/group/<name>/members/...`).

### Grant order: first user = admin in the single-tier apps

In most single-tier apps the **first user created inside the app**
(including SSO auto-registration) is automatically the app-side
admin - and a kanidm group grant cannot retroactively change that.
So grant the intended admin FIRST (`kanidm group add-members
<app>-users <admin>`), *then* the family members. Verified against
the pinned versions (2026-11-19):

- **immich** - the first created user becomes the administrator;
  `autoRegister: true` in-tree means SSO-created users count.
- **karakeep** - the first created account is auto-admin (maintainer-
  confirmed). No UI path to promote anyone else: DB update
  `UPDATE user SET role='admin' WHERE id='<USER_ID>'` on the
  sqlite in the data dir.
- **outline** - first login/registration is admin (official Users &
  roles doc); later changeable via Settings → Users.
- **papra** - `AUTH_FIRST_USER_AS_ADMIN` (default **true**, the tree
  sets nothing, so it is on): the first registrant gets the admin
  role.
- **wakapi** - first registrant is admin; there is no admin panel
  (admins just get subtle extra permissions, e.g. server-wide
  statistics).

Caveat for already-cutover apps (immich / outline / wakapi had
authentik-era users before the kanidm switch): the first-user slot
was consumed pre-cutover - check who the first user actually was
before assuming it is you.

## Backup / disaster recovery

**Velero-only.** kaniop's native S3 backup/restore is experimental
upstream (its own docs recommend CSI/Velero snapshots for
production-grade DR), so the kaniop S3 backup manifests were dropped
from this tree.

- The Velero global schedule (daily 4am, TTL 480h) picks the kanidm
  PVC through the `homelab/backup-resource: "true"` label on the
  `volumeClaimTemplate`; the PVC is `kanidm-data-0`
  (StatefulSet `kanidm-default`, both kaniop-rendered).
- Staged per-app restore: `scripts/restore/restore_cluster.sh` has
  the `statefulset/kanidm-default, auth-system, kanidm-data-0,
  kanidm` entry. Caveat: kaniop rescales the STS within its 60s
  reconcile and the STS controller auto-recreates the deleted PVC —
  if the staged restore reports "PVC already exists", `kubectl
  delete pvc/kanidm-data-0 -n auth-system` and retry that entry.
  (The general recipe is in the repo AGENTS.md.)
- **`kanidm-admin-passwords` is deliberately NOT in the Velero label
  set** (it is created at runtime by kaniop; no CRD field to label
  it, and a kubectl label would drift on re-bootstrap). It is
  regenerable: after any restore, if the secret is missing, kaniop
  re-runs account recovery on init and rewrites it; if it survived a
  PVC-only restore, it was written once at init and never rotated, so
  it still matches the restored DB. If you ever see
  `AuthenticationFailed` in the kaniop logs, delete the secret to
  force a re-bootstrap.

## Renaming the domain (idm. → auth., 2026-11)

The kanidm domain (`spec.domain`) is the SPN domain baked into the
SQLite DB; it cannot be edited in place — the Kaniop CRD CEL-guards
it (`self == oldSelf`, "Domain cannot be changed.") — and the server
silently keeps the DB value if the config disagrees. The supported
mechanism is an **offline migration** (`kanidmd domain rename`,
verified present in the pinned 1.11.2 server; kanidm book
"Domain Rename") that rewrites the DB domain and regenerates every
SPN in place. What survives: persons, passwords, groups,
memberships, OAuth2 clients. What dies: **all enrolled passkeys**
(official lockout warning — ensure every account has a password or
backup code first) and active sessions (one re-login).

The host swap (kanidm `idm.` → `auth.` while authentik holds
`auth.`) lands as two paired GitOps commits in the same window:
kanidm's `SUBDOMAIN` (this tree) and the 9 gate middlewares switch
from the hard-coded `idm` to the `auth_subdomain` cluster variable
(value `auth` — terraform untouched, the variable is frozen as
kanidm's subdomain from then on), and every `${auth_subdomain}`
reference in the authentik tree and its consumer apps becomes a
hard-coded `idm`, re-hosting authentik on the freed `idm.` label
without any terraform apply or in-cluster ConfigMap patch.
The wildcard cert covers both single labels; no DNS or cert work.

Per-cluster procedure (run on **both** production and staging
before pushing the flip commit — the CR update is admission-rejected
while the old CR exists):

```sh
kubectl scale deploy kaniop -n auth-system --replicas=0   # stop the enforcer
kubectl scale statefulset kanidm-default -n auth-system --replicas=0   # stop the server (PVC untouched — only STS *object* deletion kills it)
kubectl delete kanidm kanidm -n auth-system
# the CR sticks on kaniop's finalizer (operator is down) → strip it
# (CRs reject kubectl's default strategic-merge patch; use an
# explicit merge-patch, where null deletes the key):
kubectl patch kanidm kanidm -n auth-system --type=merge -p '{"metadata":{"finalizers":null}}'

# one-shot rename pod (the server image is FROM scratch — no shell,
# so the migration binary runs as the pod's command). The PVC is the
# kaniop-named claim kanidm-data-kanidm-default-0; pin the pod to
# the node the PVC's data lives on (the volume.kubernetes.io/selected-node
# annotation on the PVC — linstor can migrate it, but no reason to):
#   apiVersion: v1
#   kind: Pod
#   metadata: {name: kanidm-rename, namespace: auth-system}
#   spec:
#     restartPolicy: Never
#     nodeAffinity: {requiredDuringSchedulingIgnoredDuringExecution: {nodeSelectorTerms:
#       - matchExpressions: [{key: kubernetes.io/hostname, operator: In, values: [<selected-node>]}]}}
#     containers:
#       - name: rename
#         image: docker.io/kanidm/server@sha256:d87475bf…   # same digest as the CR
#         command: ["/sbin/kanidmd", "domain", "rename"]
#         # envs are the ServerConfig overlay kanidmd reads:
#         env:
#           - {name: KANIDM_DOMAIN, value: auth.<main_domain>}
#           - {name: KANIDM_ORIGIN, value: https://auth.<main_domain>}
#           - {name: KANIDM_DB_PATH, value: /data/kanidm.db}
#         volumeMounts: [{name: data, mountPath: /data}]
#     volumes:
#       - {name: data, persistentVolumeClaim: {claimName: kanidm-data-kanidm-default-0}}
# → wait for Completed (seconds at this DB size), check the log, delete the pod

# push the flip commit NOW: Flux creates the CR fresh (CEL only
# guards updates), kaniop rebuilds the STS on the existing PVC
kubectl scale deploy kaniop -n auth-system --replicas=1
```

Expected outcome: a short IdP outage (~5–10 min per cluster), the
`Initialized=True` condition back within a minute, groups/clients
reconciled by kaniop against the renamed SPNs, then a one-time
re-login (and passkey re-enrollment) for anyone using one.

## Cutover procedure (per app)

The gates deploy dormant: no HTTPRoute references them until the app
flips its component. The flip in `<app>/ks.yaml`:

```diff
-    - ../../../../../common/components/httproute/proxyauth
+    - ../../../../../common/components/httproute/oidcauth
   postBuild:
     substitute:
       ...
+      OIDC_CHAIN: chain-oidc-<app>
```

Plan: pilot one services app (`cyberchef` or `bentopdf`), verify the
forwardAuth flow end-to-end, then migrate the 7 media apps and the
OIDC applications. The authentik `proxy-application` components +
`-proxy` HelmReleases are removed in a later per-app cleanup step.

## Brittle bits

- The endpoint map is not what it looks like: the UI views router is
  nested under `/ui` (kanidm's create_https_server mounts
  `views::view_router` there), so the authorize view is `/ui/oauth2`
  and the global sign-out is `/ui/logout` — the bare `/logout` hits
  the router's 404 catch-all ("Route not found"), which bit the
  first signout URLs (commit `e76af17f` re-pointed litellm, outline
  and grafana to `/ui/logout`). The token endpoint is domain-level
  (`/oauth2/token`); issuer/discovery/userinfo/JWKS are per-client
  under `/oauth2/openid/<client>`.
- The backend TLS chain is `kanidm-tls` (leaf, SAN
  `auth.${DOMAIN}`) signed by the self-signed `kanidm-ca` anchor,
  trusted in-cluster via the BackendTLSPolicy `caCertificateRefs`
  and by the CLI task (`KANIDM_CA_PATH`). If either secret ever
  holds a corrupt cert (symptom: TLS clients fail with
  `UnknownIssuer`; the `mise run kanidm` task's preflight catches a
  broken key and exits early), regenerate with
  `kubectl delete secret -n auth-system kanidm-ca kanidm-tls` —
  cert-manager re-issues the CA keypair and the leaf from the
  Certificate objects still managed by this tree, and the kanidm
  pod restarts onto the new leaf. Both secrets are regenerable
  state (the CA keypair exists nowhere else), so nothing is lost.
  The `kanidm-admin-passwords` secret is untouched by the rotation.
- The kanidm subdomain follows the `auth_subdomain` cluster variable
  (value: `auth`) in `kanidm/ks.yaml` and all 9 gate middlewares
  (`Provider.Url`, `assertClaims`) — one source of truth, so the
  gates and the CR cannot drift apart. The variable is frozen as a
  consequence: the rendered domain is DB-baked (the CR field is
  CEL-locked), so a terraform flip of `auth_subdomain` would break
  the Kanidm CR apply. Moving the domain is the offline rename
  runbook below (which also changes the variable value, breaking
  the frozen assumption on purpose).
- The authentik side is the mirror image: every `${auth_subdomain}`
  reference in the authentik tree and its ~20 consumer apps was
  swapped to a hard-coded `idm` in the same commit pair; that
  hard-coding dies with authentik at decommission (Phase 5).
- Kanidm's OAuth2 authorization codes are single-use and expire 60 s
  after consent (verified in 1.11.2, `check_oauth2_authorise_permit`
  sets `expiry = now + 60`). A replayed or slow callback (page
  refresh, retrying a failed login, a stale tab re-submitting the
  old `?code=` URL) therefore hits `POST /oauth2/token` with
  `invalid_request` (kanidm log: "Expired token exchange request")
  and the app's UI shows a generic "OAuth authentication failed".
  It is not a misconfiguration: start the flow from a fresh
  login-button click and complete it without refreshing. Watch for
  it when debugging native-OIDC app logins: a 400 from the token
  endpoint with no `error_description` is the stale-code signature,
  not a credentials or scope problem.
- Session-key URN key is `secretKey` (camelCase) — the `secret/key`
  component's emitted key; the media shared key is
  `urn:k8s:secret:media-oidc-secret-key:secretKey`.
- The traefik-oidc-auth plugin (yaegi-compiled into the Traefik pods
  alongside crowdsec-bouncer): a plugin load failure takes the whole
  traefik-admin deployment down, so version bumps must not
  auto-merge.
- The gates serve a footer-free 403 page: the plugin's built-in error
  page hard-codes a "Powered by traefik-oidc-auth" vendor link, so
  each gate's `ErrorPages.Unauthorized.FilePath` points at
  `403.html` from the `traefik-oidc-error-pages` ConfigMap
  (`ingress/traefik` tree, mounted into the traefik pods by the
  HelmRelease `volumes` block). If the file goes missing from the
  pod, the plugin silently falls back to the built-in page with the
  footer — a missing mount is cosmetic, not a failure.
- Apps that key their SSO user row on the IdP `sub` claim orphan that
  row at the authentik→kanidm cutover (kanidm issues a new sub for
  the same person). Standing per-app remedies:
  - **immich** (`services`): one-time `UPDATE "user" SET "oauthId" =
    NULL WHERE email = '...';` — the next kanidm login auto-relinks
    the new sub by email (`auth.service` email-link branch; immich's
    admin panel says "Remember to unlink all OAuth accounts before
    migrating to a new provider" — this is the DB form of that).
    Symptom without the fix: the exact banner "OAuth authentication
    failed" even though the token exchange succeeded.
  - **grafana** (`platform`): `auth.oauth_allow_insecure_email_lookup:
    "true"` (commit `07986580`) — grafana 11+ disables the email
    attach by default, so a sub-mismatched row fails user sync.
  - **wakapi** (`services`): user rows are keyed on the
    (auth_type, sub) pair (`users.auth_type`/`users.sub`, unique
    index idx_oidc). Per pre-cutover user: `UPDATE users SET
    auth_type = 'kanidm', sub = '<kanidm person uuid>' WHERE
    auth_type = 'authentik';` — without it the first kanidm login
    creates a suffixed duplicate account through the signup path
    (WAKAPI_OIDC_ALLOW_SIGNUP=true). The client also needs
    allowInsecureClientDisablePkce (wakapi's authorize redirect
    sends no code challenge, same class as the outline fix).
  - **onyx** (`ai`): three gotchas. First, SSO users are keyed
    on the sub (`oauth_account.account_id`, the fastapi-users
    OAuthAccount row) with email auto-linking hardcoded off (a
    second-IdP-account-takeover guard), so a pre-cutover user's
    first kanidm login provisions a DUPLICATE user row instead of
    re-attaching. Per pre-cutover user, in the onyx postgres:
    `UPDATE oauth_account SET account_id = '<kanidm person uuid>'
    WHERE oauth_name = 'openid' AND user_id = <user row id>;`
    (verify the live oauth_name with
    `SELECT DISTINCT oauth_name FROM oauth_account;` first).
    Second, since the v5 `sso_provider` table the OIDC provider
    config (discovery URL, client id/secret, scopes, pkce, allowed
    domains) lives in the onyx postgres, seeded ONCE from the
    env vars — env changes afterwards do nothing. The supported
    write path is the admin UI's SSO provider page (the
    /admin/sso provider API: discovery URL is fetched-and-validated
    on save, credentials masked, the client cache TTL is ~10min).
    So the cutover step is: push the GitOps commit (kaniop emits
    the credentials secret), then in the onyx admin UI point the
    provider at the kanidm discovery URL (alias form, see the
    endpoint map above) + the new client id/secret from the
    onyx-kanidm-oauth2-credentials secret. The only env var that
    still flows from GitOps into the row is OIDC_SCOPE_OVERRIDE
    (applies only when the row has no `scopes` key of its own). Do the flip while the old
    login still works (authentik is up until the Phase 5 cleanup) and
    verify the kanidm login in a fresh incognito session - a failed
    flip is reversible from the still-live session. Out-of-band
    recovery (UI unreachable, e.g. a broken kanidm client after the
    flip): the `config` column is PLAINTEXT JSON in the MIT build -
    `encrypt_string_to_bytes` is a versioned no-op outside the
    EE/cloud encryption - so psql into the onyx postgres and
    `SELECT name, enabled, config::text FROM sso_provider;` /
    `UPDATE sso_provider SET config = convert_to('<known-good
    JSON>','UTF8') WHERE name='openid';` - no restart needed (the
    client cache TTL is ~10min, restart the api pod to force it).
    The kanidm row's JSON is `{client_id: 'onyx',
    client_secret: <kaniop secret>, legacy_callback: true,
    openid_config_url: <per-client discovery, alias form>}` -
    `legacy_callback` must stay true so the callback remains
    /auth/oidc/callback (the new-style rows would use
    /api/auth/oidc/openid/callback, which the kanidm client did
    not register). Third, KNOWN BLOCKER since the flip to
    kanidm: every /auth/oidc/openid/authorize 500s. httpx-oauth
    0.15.1 (pinned by onyx v5.1.1; the crash is still in
    0.17.0 and on onyx main) filters the discovery doc's
    revocation_endpoint_auth_methods_supported down to
    client_secret_basic/client_secret_post and indexes [0] -
    kanidm hardcodes that list to ["none"] next to a
    revocation_endpoint, so the filter yields an empty list and
    OpenID.__init__ raises IndexError (httpx_oauth/clients/
    openid.py:97). Reported upstream as frankie567/httpx-oauth
    issue #346 (a kanidm user, May 2026, identical traceback) -
    closed without a code change; no onyx-side report, and
    onyx still pins the unfixed version. A runtime sitecustomize
    workaround was built and validated but intentionally NOT
    shipped. Until upstream lands a fix: either wait for an
    onyx version that ships a fixed httpx-oauth, or set the
    row back to the authentik config (the onyx-oidc authentik
    application is still deployed, release ai/onyx-oidc):
    client_id/client_secret from the ai/onyx-oidc-authentik-
    application secret (clientID/clientSecret keys),
    openid_config_url = https://idm.<main_domain_websecure>/
    application/o/onyx/.well-known/openid-configuration
    (issuer URL is in the secret's issuerURL key),
    legacy_callback: true (redirect stays /auth/oidc/callback);
    or drop to the password auth mode instead. DECISION (2026-11-19,
    see docs/decisions/2026-11-19-onyx-kanidm-cutover-hold.md):
    onyx stays on authentik until an onyx version ships a fixed
    httpx-oauth, onyx is ditched, or it moves to password-only
    auth - so the Phase 5 authentik teardown is blocked by onyx.
    The kanidm client + onyx-users group were REMOVED from the
    tree on 2026-11-19 (onyx's HelmRelease and discovery env var
    are back on the authentik application, so nothing references
    the kaniop secret); retrying the cutover means recreating the
    client + group (Phase 4 recipe above), re-pointing the HR at
    the kaniop credentials, and flipping the sso_provider row.
  - **karakeep** (`services`) and **papra** (`services`): keying is
    safe — both are better-auth based with email-based account
    linking enabled (allowDangerousEmailAccountLinking / the global
    account.accountLinking), so the first kanidm login re-links the
    new sub onto the existing user row by email; no DB fix.
  - **litellm** (`ai`, the proxy SSO): the SSO upsert matches on
    `sso_user_id` (the sub), then falls back to email, so
    pre-cutover users CAN log in after the switch (email attach)
    but their `sso_user_id` stays the stale authentik sub —
    one-time patch per pre-cutover user:
    `UPDATE "LiteLLM_UserTable" SET "sso_user_id" = '<kanidm person uuid>'
    WHERE "sso_user_id" = '<authentik sub>';` (run in the litellm
    postgres pod). No patch still works; the patch keeps the sub
    column consistent with the new IdP.
  - **forgejo** (`services`): user rows are sub-keyed
    (`users.login_name` = the IdP sub), but `ACCOUNT_LINKING: auto`
    makes the cutover self-healing — the first kanidm login fails
    user creation with the email-already-used error and gitea's
    auto-linking attaches the new kanidm account to the existing
    user by email (`ErrEmailAlreadyUsed -> linkAccount`), so no DB
    patch. Two behavioral notes: (1) the provider was renamed
    "Authentik" -> "Kanidm", so the callback path is
    `/user/oauth2/Kanidm/callback` and the pre-cutover
    `external_login_user` rows (keyed on the old auth source id) are
    dead but harmless (they surface nothing; the new link row is
    created by the auto-link); (2) `is_admin`/`is_restricted` are
    re-synced from the forgejo claim on EVERY login, so a CLI grant
    to `forgejo-users`/`forgejo-admins`/`forgejo-restricted` takes
    effect on the user's next sign-in - no manual admin toggle. The
    access model is three symmetric CLI-managed grant tiers (the
    kanidm mirror of the authentik gituser/gitadmin/gitrestricted
    tiers), each with its own scopeMap gate entry - no kaniop-managed
    base group (a kaniop-managed group's membership is reconciled to
    its spec.members, so it cannot carry CLI human members).
  - **renovate-operator** (`services`): no user table - the operator
    session is keyed on the OIDC sub in its session store and
    access is decided per request from the groups claim, so there is
    nothing to re-link at cutover. The one moving part is
    `authorization.defaults.adminGroups`, which now matches the
    kanidm `renovate-admins` group SPN instead of the authentik
    group slug (the operator lowercases and exact-matches the
    groups-claim values, and kanidm emits each transitive group as
    both a UUID and an SPN entry).
  Auto-registered post-cutover rows are unaffected; only pre-cutover
  users need the fix. Check each Phase 4 app's user-table keying
  (sub vs email vs preferred_username) before its cutover — the
  one-at-a-time migration order exists precisely to isolate each
  app's variant.
