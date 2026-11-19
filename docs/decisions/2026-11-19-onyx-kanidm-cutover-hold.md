# ADR: onyx — hold the authentik→kanidm OIDC cutover, keep onyx on authentik

- **Status**: accepted
- **Date**: 2026-11-19
- **Applies to**: `kubernetes/apps/base/ai/onyx/` (sso_provider row, the
  deployed `onyx` KanidmOAuth2Client + `onyx-users` KanidmGroup), the
  Phase 5 authentik teardown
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

The kanidm client + `onyx-users` group stay deployed but dormant —
the cutover is parked, not reverted.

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
  Brittle bits): `kanidm group add-members onyx-users <user>`, the
  first-login flow, and the per-user `oauth_account` sub patch
  (onyx keys SSO rows on the sub, email auto-linking hardcoded off).
- Optional upstream nudge: comment on / reopen
  [httpx-oauth#346](https://github.com/frankie567/httpx-oauth/issues/346)
  ("still crashing in 0.17.0, kanidm users blocked") — highest-leverage
  way to get it fixed without local hotpatching.
