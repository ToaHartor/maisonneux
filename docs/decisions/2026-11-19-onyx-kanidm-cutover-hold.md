# ADR: onyx — hold the authentik→kanidm OIDC cutover, keep onyx on authentik

- **Status**: accepted
- **Date**: 2026-11-19
- **Applies to**: `kubernetes/apps/base/ai/onyx/` (sso_provider row), the
  Phase 5 authentik teardown. (The `onyx` KanidmOAuth2Client +
  `onyx-users` KanidmGroup were deployed for this cutover and
  REMOVED from the tree on 2026-11-19 - see the addendum.)
- **Related commits**: `fbf6acae` (GitOps cutover), `8f442029`
  (Brittle-bits KNOWN BLOCKER entry)
- **Vault decision note**: `04 - Agents/decisions/2026-11/2026-11-19-onyx-kanidm-cutover-hold.md`

## Context

The onyx authentik→kanidm cutover (Phase 4) was completed GitOps-side:
the `onyx` KanidmOAuth2Client + CLI-managed `onyx-users` group are
deployed, kaniop emits `ai/onyx-kanidm-oauth2-credentials`, and the
live `sso_provider` row was flipped to the kanidm discovery URL.

Since the flip, **every `/auth/oidc/openid/authorize` request 500s**.
Root cause (verified against the running pod's traceback and the
upstream sources):

- onyx v5.1.1 pins **httpx-oauth 0.15.1**, whose `OpenID.__init__`
  filters the discovery doc's `revocation_endpoint_auth_methods_supported`
  down to `client_secret_basic`/`client_secret_post` and indexes `[0]`.
- kanidm (1.11.2; hardcoded through upstream master) advertises
  `["none"]` next to a `revocation_endpoint`, so the filter yields `[]`
  and the constructor raises `IndexError`
  (`httpx_oauth/clients/openid.py:97`).
- Unfixed upstream as of **0.17.0** and on onyx `main` (still pins
  0.15.1). The exact bug is
  [frankie567/httpx-oauth#346](https://github.com/frankie567/httpx-oauth/issues/346)
  (a kanidm user, May 2026, identical traceback) — closed 2026-05-21
  "completed" with **no code change**.
- The crash is in client *construction* against kanidm's live discovery
  doc, so the write path is irrelevant: the direct-SQL lane and the
  admin-GUI lane (v5.1.1 save-time validation is URL/SSRF-only, no
  client build) both land on the same wall at the first login.
- A validated runtime workaround (a `sitecustomize` patch mounted on
  the api pod) was built, tested against the live discovery doc, and
  **intentionally not shipped** (user declined hotpatching a
  prebuilt image).

## Decision

**Keep onyx on authentik until one of the revisit triggers.** The
`sso_provider` row points back at the `onyx-oidc` authentik
application (still deployed, release `ai/onyx-oidc`):

- `client_id`/`client_secret` from
  `ai/onyx-oidc-authentik-application` (`clientID`/`clientSecret`)
- `openid_config_url =
  https://idm.<main_domain_websecure>/application/o/onyx/.well-known/openid-configuration`
  (secret's `issuerURL` key)
- `legacy_callback: true` (callback stays `/auth/oidc/callback`)

The kanidm client + `onyx-users` group were removed from the tree
on 2026-11-19 (addendum below) — the cutover is parked and the
kanidm-side objects no longer exist; onyx's HelmRelease and
`OPENID_CONFIG_URL` env are back on the authentik application, so
nothing references the kaniop credentials secret.

**Revisit only when:**

1. an onyx version ships a fixed httpx-oauth (watch the renovate
   image bump; verify the `revocation_endpoint_auth_methods_supported`
   filter is guarded before re-attempting), **or**
2. onyx is ditched from the cluster, **or**
3. onyx is switched to email/password-only auth (flip `AUTH_TYPE` in
   the HR `configMap` env, create local users in the onyx UI).

## Consequences / watch list

- **The Phase 5 authentik teardown is blocked by onyx**: the `onyx-oidc`
  application (and authentik itself) must stay up until a trigger
  above fires.
- One-time cutover steps that still apply when we re-attempt (see
  Brittle bits): recreate the `onyx` KanidmOAuth2Client +
  `onyx-users` group (Phase 4 recipe in the auth-system README),
  re-point the HR at the kaniop credentials secret, then
  `kanidm group add-members onyx-users <user>`, the first-login
  flow, and the per-user `oauth_account` sub patch
  (onyx keys SSO rows on the sub, email auto-linking hardcoded off).
- Optional upstream nudge: comment on / reopen
  [httpx-oauth#346](https://github.com/frankie567/httpx-oauth/issues/346)
  ("still crashing in 0.17.0, kanidm users blocked") — highest-leverage
  way to get it fixed without local hotpatching.

## Addendum (2026-11-19): kanidm-side objects removed

Onyx is not used in the meantime, so the parked kanidm objects were
removed rather than kept dormant:

- `kubernetes/apps/base/ai/onyx/app/oauth2-client.yaml` deleted
  (the `onyx` KanidmOAuth2Client + `onyx-users` KanidmGroup CRs;
  kaniop deletes both live objects on the next reconcile).
- The onyx HelmRelease re-pointed at the authentik application
  secret (`${APP}-oidc-authentik-application`, `clientID`/
  `clientSecret` keys), `OPENID_CONFIG_URL` back on the authentik
  per-app discovery URL, and `OIDC_PKCE_ENABLED` dropped — the
  env matches the live authentik `sso_provider` row.
- No functional change for onyx: it stays on authentik exactly as
  before. The revisit triggers above are unchanged; a re-attempt
  recreates the client + group first.
