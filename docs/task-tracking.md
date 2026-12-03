# Task tracking

> This project's configuration contract, read by `/task-registry`. Declared from
> `AGENTS.md` below the managed block's end marker — never inside the block,
> which `/sync` replaces wholesale. `docs/` is outside every syncable root, so
> what is chosen here survives a template update.
>
> Only the keys this project actually decides are listed. Everything omitted
> takes the shipped default; start from
> `.agents/skills/task-registry/templates/task-tracking.md` for the full
> annotated set.

```ini
[tracker]
provider = github
repository = Joaovsales/jplugin-agentic-development

; Scheduled routines may publish directly. The operator separately opts this
; host into trusting project policy with TASK_REGISTRY_TRUSTED_CONFIG=1.
require_write_approval = false

; ---------------------------------------------------------------------------
; Selection and routing. The label vocabulary below is the one this repository's
; issues actually carry; `kind_precedence` and `[routines.selectors]` are the
; shipped defaults, restated so a vocabulary change is a one-file edit here
; rather than a code edit.
[routines]
claim_label = in-progress
escalation_label = needs-investigation
kind_precedence = bug, design-decision, simplify, tech-debt, enhancement, documentation

[routines.selectors]
plan = design-decision
fix = bug, tech-debt
improve = enhancement, documentation
simplify = simplify

; What each routine RUNS. Replaces wholesale, so every selected routine needs a
; chain here. `build` carries one though it is deferred (#97/#98), so
; `task-registry workflow <ref>` can answer "this routine owns your issue and is
; not runnable yet" instead of "no routine owns it" — a different fact, and one
; that should not send a correctly labelled issue back to triage.
[routines.skills]
plan = /plan, /wrap-up-session
fix = /debug, /quality-gate, /wrap-up-session
improve = /plan, /build, /quality-gate, /wrap-up-session
simplify = /make-it-simpler, /plan, /build, /quality-gate, /wrap-up-session
build = /build, /quality-gate, /wrap-up-session
```

GitHub claims keep the configured claim label and set native issue status to
`In progress` when the repository supports GitHub's issue-status preview. A 200
response with a null status is treated as an unsupported-preview skip, so the
successful label claim remains successful. Retries repair queue or missing
status, preserve `In review` and later states, and leave an issue closed. If
GitHub Actions supplies a matching GitHub.com run context, the claim adds one
deduplicated comment when the complete comment history and authenticated author
can be verified; otherwise attribution is skipped with a warning. Local
providers and dry runs do not write to GitHub.

Status reads and writes use REST API version `2026-03-10`; GitHub documents issue
statuses as a public preview. The API does not support conditional headers on
PATCH, so a concurrent close or later-status change after the final GET can
still race with the status write. The implementation skips issues already
closed at that GET and only writes from missing, Backlog or Todo. See [Update an
issue](https://docs.github.com/en/rest/issues/issues?apiVersion=2026-03-10) and
[REST API best practices](https://docs.github.com/en/rest/using-the-rest-api/best-practices-for-using-the-rest-api).

## Credentials

None are read from this file. GitHub uses whatever credential `gh api user` succeeds with.
