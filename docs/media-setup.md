# Media environment setup

## Prerequisites

The media stack setup requires NFS storage mounts to persist downloads and medias in general.

The mount creation guide in TrueNAS is handled in nfs-mounts.md, so this is a prerequisite to the media environment.

## Qbittorrent setup

- In Downloads:
  - Set `Default save path` to `/downloads/complete`
  - Set `Keep incomplete torrents` to `/downloads/incomplete`
  - Set `Copy .torrent files` to `/downloads/torrentfiles`

TODO : VPN setup

## Jellyfin wizard

Jellyfin needs to be set up with the wizard. We create an admin user and password that will be used for the next steps to generate API keys.

Keep in mind that we can add additional users including admins using the OIDC provider.

For a specific OIDC provider, the login button must be added.

In Dashboard -> Branding, add the login disclaimer and the css code :

```html
<form action="https://subdomain.domain/sso/OID/start/ProviderName">
  <button class="raised block emby-button button-submit">Sign in with SSO</button>
</form>
```

```css
a.raised.emby-button {
  padding: 0.9em 1em;
  color: inherit !important;
}

.disclaimerContainer {
  display: block;
}
```

### OIDC setup (Kanidm)

The authentik provider above is superseded by the Kanidm one below (it is kept around as a rollback switch - disable it, don't delete it). The Kanidm OAuth2 client and its role groups live in the jellyfin app tree (`kubernetes/apps/base/media/jellyfin/app/oauth2-client.yaml`); kaniop emits the credentials into `jellyfin-kanidm-oauth2-credentials` in the `media` namespace.

Retrieve the oidc secret :

- OIDC id : `kubectl get secret/jellyfin-kanidm-oauth2-credentials -n media --output=jsonpath='{.data.CLIENT_ID}' | base64 -d`
- OIDC secret : `kubectl get secret/jellyfin-kanidm-oauth2-credentials -n media --output=jsonpath='{.data.CLIENT_SECRET}' | base64 -d`
- OID endpoint : `https://` + kanidm domain + `/oauth2/openid/jellyfin`, where the kanidm domain comes from `kubectl get kanidm kanidm -n auth-system --output=jsonpath='{.spec.domain}'`. This is the per-client **issuer** (kanidm's issuers are per-client, unlike authentik's per-application ones) : the plugin's OID endpoint field is an issuer, it appends `/.well-known/openid-configuration` itself, and kanidm serves that discovery document at exactly `<issuer>/.well-known/openid-configuration`.

With the data from the secret, follow the setup with Kanidm on Jellyfin's side.

- Name of the OID Provider : `Kanidm`
- OID endpoint : per-client issuer URL from above
- Client ID and secret : OIDC id and secret
- Provider access : Enabled
- Enable Authorization by Plugin
- Roles :

```text
media-viewers@<kanidm domain>
```

- Admin Roles :

```text
media-admins@<kanidm domain>
```

- **Inside the provider settings** (per-provider, not global): tick
  "Enable Role-Based Folder Access", then do the folder mapping for each
  listed role, allowing access in accordance to the groups. Without that
  checkbox the mappings are never applied and every SSO user ends up with
  zero folders. Role values are the kanidm group SPNs : the `groups` claim
  carries one uuid + one SPN per group, so the SPN is the matchable value
  (an authentik-era mapping on bare group names does not carry over).
  - The folder set is computed at the **next SSO login** — mapping edits and
    new group grants apply on re-login, not live.

- Role Claim

```text
groups
```

- OIDC Scopes: (Request Additional Scopes)

```text
groups
```

- Scheme override : `https`

Grant the roles from the CLI (`mise run kanidm <environment>`) - the groups are declared in GitOps but their membership is CLI-managed. The two media-wide groups are the only media roles (the per-app `jellyfin-viewers` / `jellyfin-admins` tiers were dropped, and kaniop deletes the live groups). Viewer access : `kanidm group add-members media-viewers <name>` ; admin access : `kanidm group add-members media-admins <name>` - the full-stack admin : jellyfin with the admin role AND the whole *arr/downloader stack. Any of these memberships opens the login - the client's scope map lists them, one entry per group, flat model with no base group.

Migration (one-time, same UI pass as re-pointing the role values above) : capture the old tier memberships before the push (`kanidm group list-members jellyfin-viewers`, `kanidm group list-members jellyfin-admins`), then grant the equivalent media-wide tier afterwards (`media-viewers` for the viewers, `media-admins` for the admins). Also re-point the folder-mapping roles : the role-based folder access maps are keyed on the role values (the SPNs), so the old `jellyfin-viewers@` / `jellyfin-admins@` mappings never match once the groups are gone - recreate them under `media-viewers@` / `media-admins@`.

Note the split of duties : the login itself is gated at the IdP by the client's scope map - only members of `media-viewers` / `media-admins` can complete the authorize step, everyone else gets an Access Denied there. The Roles / Admin Roles settings above only decide the role once inside.

Existing accounts : kanidm issues a new `sub` per person, so the plugin cannot reuse the authentik-era SSO link on the first Kanidm login. Non-admins re-attach automatically by username match (kanidm's `preferred_username`); admin accounts are never auto-linked and must be linked manually from the user's settings, or they land on a fresh account. Watch state (playback progress, favorites) lives on the account - link before relying on it.

Finally, disable the `Authentik` provider (do not delete it : re-enabling it is the rollback).

### OIDC setup (legacy - authentik)

Retrieve the oidc secret : `kubectl get secret/jellyfin-oidc-authentik-application -n jellyfin -o yaml`.

We can directly decode the data for our needs.

- OIDC id : `kubectl get secret/jellyfin-oidc-authentik-application -n jellyfin --output=jsonpath='{.data.clientID}' | base64 -d`
- OIDC secret : `kubectl get secret/jellyfin-oidc-authentik-application -n jellyfin --output=jsonpath='{.data.clientSecret}' | base64 -d`
- Issuer URL : `kubectl get secret/jellyfin-oidc-authentik-application -n jellyfin --output=jsonpath='{.data.issuerURL}' | base64 -d`

With the data from the secret, follow the setup with Authentik on Jellyfin's side.

- Name of the OID Provider : `Authentik`
- OID endpoint : issuer URL
- Client ID and secret : OIDC id and secret
- Provider access : Enabled
- Enable Authorization by Plugin
- Roles :

```text
Admins
Media Users
```

- Admin Roles :

```text
Admins
```

- Enable role-based folder access

Do the folder mapping for each listed role and allow access in accordance to the groups.

- Role Claim

```text
groups
```

- OIDC Scopes: (Request Additional Scopes)

```text
groups
```

- Scheme override : `https`

## Jellyseerr wizard

Jellyseerr requires a first setup after installation to link the Jellyfin server. Make sure to have intialized the Jellyfin server with a local admin user.

1. Go to the Jellyseerr main page
2. Select "Jellyfin" as the media server
3. In the Jellyfin wizard, enter the following :
   - Server url is `jellyfin.jellyfin.svc.cluster.local`. No SSL and default port 8096.
   - Admin email should point to the admin account email (e.g admin email of the cluster)
   - Admin user and email should correspond to the Jellyfin admin user

In the future, with OIDC support, we may have to assign groups automatically (admin users)

## Jellystat wizard

Despite providing a master user and password, it can only be used as a recovery account in case the admin user is lost.

Therefore, we have to go through the wizard to link the Jellyfin server.

0. Prerequisite : create an API key in the Jellyfin dashboard (Advanced > API keys).
1. Go to the Jellystat main page
2. Enter credentials to create the admin user and confirm
3. Enter `http://jellyfin.jellyfin.svc.cluster.local:8096` as the server `URL` and enter the created API key in `0.` in `API key`, then save details.
