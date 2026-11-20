# Domain docs

**Layout: single-context** (one context for the whole repo — this is a
monorepo of cluster config, not a multi-package codebase).

| Artifact | Location | Status |
|---|---|---|
| Glossary | `GLOSSARY.md` (repo root) | to be created — start with the terms that keep coming up (stages, tiers, the grant model, the app-file trio) |
| ADRs / decision records | `docs/decisions/` | existing repo convention (`YYYY-MM-DD-<topic>.md`, per AGENTS.md), not a new `docs/adr/` |

## Consumer rules (read these first)

- **Before designing or naming anything** (a new app, a group, a
  variable, a script flag): read `GLOSSARY.md` if it exists and use
  its terms. If a concept you need is missing, add a one-line entry
  (term → plain-language definition) in the same change that
  introduces it.
- **When making a durable decision** (trade-off, rejected alternative,
  operational constraint): write a decision record in
  `docs/decisions/` named `YYYY-MM-DD-<topic>.md` and add one line to
  the `docs/README.md` decisions index. Do not invent a new
  `docs/adr/` tree — this repo's ADR location is `docs/decisions/`.
- **Before assuming a "why"** about existing config: check
  `docs/decisions/` first; many counter-intuitive choices (the flat
  scopeMap model, the onyx hold, the Talos/K8s pin coupling) are
  recorded there with their rationale.
- Glossary entries stay one line each; the *why* lives in the
  decision record, the *what* in the glossary. Link between them.
