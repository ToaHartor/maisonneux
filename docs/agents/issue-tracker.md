# Issue tracker

**Tracker:** Forgejo Issues (self-hosted instance, Forgejo 15 LTS)
**Repo:** the Forgejo repository the `forgejo` git remote points to —
resolve the host and repo slug from `git remote get-url forgejo`; do
NOT hard-code the instance host in this tree (the repo is mirrored to
public GitHub).
**Web UI:** the `/issues` page of that repo on the instance.

## How skills read and write issues

- **API (preferred for agents):** REST v1 at
  `https://<FORGEJO_HOST>/api/v1/repos/<FORGEJO_REPO>/...` (both
  resolved from the git remote, see below), authenticated with the
  `FORGEJO_TOKEN` environment variable
  (defined in `~/.config/mise/config.toml`; load it with
  `mise env --shell=fish` or source the mise environment).
  Header: `Authorization: token $FORGEJO_TOKEN`.
- **Web UI:** everything the API does is also in the UI; use it for
  one-off human triage.
- **`tea` CLI (Gitea/Forgejo):** not installed; optional. If wanted,
  `go install code.gitea.io/tea/cmd/tea@latest` and `tea login`
  against the instance host.

> **Do NOT use the `forgejo` MCP server in this environment** — it is
> built for a different Forgejo version and does not work against this
> v15 LTS instance (its tools fail to connect).

## Resolving host and repo slug (fish)

The host name of the `forgejo` remote is the instance host; the API
and Web UI are served over plain HTTPS on that hostname:

```fish
set FORGEJO_HOST (git remote get-url forgejo | string replace -r '.*@([^:]+):.*' '$1')
set FORGEJO_REPO (string replace -r '^.*[/:](\S+/\S+)\.git\s*$' '$1' (git remote get-url forgejo))
# FORGEJO_HOST = the instance hostname (from the ssh://git@host:port/... form),
# FORGEJO_REPO = "<owner>/<repo>" (assumes the remote URL ends in .git -
# git's own URLs do; if yours doesn't, trim the suffix by hand)
```

## API examples

(Assumes `FORGEJO_HOST` and `FORGEJO_REPO` from above, plus
`FORGEJO_TOKEN` from the mise environment.)

```fish
# list issues (note: Gitea/Forgejo issues endpoints also return PRs -
# filter by the `pull_request` field being null, or use `?type=issues`)
curl -s -H "Authorization: token $FORGEJO_TOKEN" \
  "https://$FORGEJO_HOST/api/v1/repos/$FORGEJO_REPO/issues?state=open&limit=20"

# create an issue (labels by name; add labels first if they do not exist)
curl -s -X POST -H "Authorization: token $FORGEJO_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"title": "...", "body": "...", "labels": "..."}' \
  "https://$FORGEJO_HOST/api/v1/repos/$FORGEJO_REPO/issues"

# comment on an issue
curl -s -X POST -H "Authorization: token $FORGEJO_TOKEN" \
  -H 'Content-Type: application/json' -d '{"body": "..."}' \
  "https://$FORGEJO_HOST/api/v1/repos/$FORGEJO_REPO/issues/<n>/comments"

# close an issue (open: "state": "open")
curl -s -X PATCH -H "Authorization: token $FORGEJO_TOKEN" \
  -H 'Content-Type: application/json' -d '{"state": "closed"}' \
  "https://$FORGEJO_HOST/api/v1/repos/$FORGEJO_REPO/issues/<n>"
```

(Field naming: an issue's number is `number` in the API response,
not `index`.)

## Conventions

- Human work items that are not yet PRs live here; Renovate's
  dependency-update PRs are the main existing "issue-like" surface in
  this repo and are managed by Renovate, not by hand.
- When a ticket is implemented, link the PR to the issue in the PR
  body (`Closes #<n>`) so the issue auto-closes on merge.
- Keep issue titles imperative and short; put context and the
  acceptance criteria in the body.
