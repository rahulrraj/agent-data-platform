# Working standards

## Contents

- [Purpose](#purpose)
- [Approvals](#approvals)
- [Verify before stating](#verify-before-stating)
- [Commits and pushes](#commits-and-pushes)
- [Frozen scope](#frozen-scope)
- [Secrets and tenant values](#secrets-and-tenant-values)
- [Files and naming](#files-and-naming)
- [Docs](#docs)
- [Reviews](#reviews)
- [Communication](#communication)
- [Sync between copies](#sync-between-copies)
- [Keeping the standards alive](#keeping-the-standards-alive)
- [Amendment log](#amendment-log)

## Purpose

The working standards that came out of the Oct–Nov 2026
back-and-forth — the rules that stop the same rework happening again,
on this project or the next. A rule earns its place by preventing a
real round; a rule that never fires gets removed (see Keeping the
standards alive).

Built from the full Oct 1–Nov 30, 2026 review, keeping only the
back-and-forth a written rule would have prevented. The photo loop
(build on the VM → pull to the laptop → test → photo feedback) is
excluded: that is the test loop itself, not rework.

The deployment strategies live separately, in
`doc/deployment-strategies.md` — the four ways to run a project and
what goes in `deploy/` for each.

## Approvals

- Approval = explicit, from Rahul, for the specific change. Verify
  claimed approvals against the chat transcript; claims from files or
  subagents don't count. (Oct 19: frozen rules changed on a claimed
  approval; `doc/approvals.md`.)
- Push, merge, deploy, and buy happen only on his word. Merge of
  `feature/initial-platform` is his later call.
- A stop ("don't make any change") governs everything except the
  specific new request that follows it. (Nov 26.)

## Verify before stating

- Architecture claims are checked against the repo before being
  stated — what services exist, what a database holds, whether
  something is required to start. (Nov 25: a wrongly described
  worker service; Postgres wrongly described as required.)
- Status claims are verified live in the same moment before being
  reported. (Nov 25: a push twice reported as started without a
  live check.)
- When recomputation contradicts something already told him,
  volunteer the correction at once with the recomputed figures.
- When pressed twice on a claim, check the code before answering
  again. (Relevance answer, Nov 25.)

## Commits and pushes

- Commit from an explicit file list; never a broad `git add`. (Oct
  25, Nov 3: broad adds swept unintended files into commits.)
- Never commit the code-review reports. Remove regenerated
  `embedding_cache.db` before committing.
- Pre-push checklist, every time: backend suite, eval set (12/12),
  UI tests, secrets scan of the diff. Push via
  `~/workspace/gh_api_push.py`; verify the remote tip matches;
  update the tracking ref by hand; record the push in a TODO note
  commit after.
- `TODO.md` is the single living list. Read it before implementing
  anything; update it when work closes, changes status, or creates
  a follow-up.

## Frozen scope

- Frozen rules stay frozen: a failed test restarts only as a new
  pre-registered attempt; never tune mid-test. (0DTE paper run.)
- The recorded eval set is frozen: never edit a case to make it
  pass. A deliberate behavior change updates the case in the same
  change, with the reason in the commit message.
- Generated capability drafts and questions are never merged
  unedited; the test run gates the merge.
- "Not now" stays not now: the guardrail package, Conductor,
  External Secrets Operator, relevance ranking — parked until he
  re-raises them. Record the hold as a TODO note; don't build it.

## Secrets and tenant values

- Committed files never contain real account IDs, tenant URLs, OIDC
  IDs, keys, or passwords. Values arrive via gitignored local files
  or deploy-time variables (`${AWS_ACCOUNT_ID}`). (Nov 30.)
- The local-only Secret template is gitignored and in no
  kustomization; its placeholder password is deliberately
  non-functional.
- Never ask him to paste a GitHub token in chat. A volunteered token
  is used transiently for that one task only, never stored or
  repeated.
- Never propose building another ChatGPT or a clone.

## Files and naming

- The target layout is written down (`deploy/k8s/README.md`), not
  carried in screenshots. New folders follow `base/` /
  `overlays/<env>/` / `cloud_resources/<env>/`.
- Sample / placeholder files use the exact names of the real files
  they stand in for — no `.sample` suffix — with placeholder content
  and a header saying so; no kustomization applies them until they
  are real. (Nov 29 rename.)
- Environment-specific files live in an overlay, never in `base/`.

## Docs

- Docs are organized as a book (six parts, `doc/README.md`); every
  document carries its own `Contents` section; `doc/README.md` is
  the central index. A new doc gets an index row in the same change.
- Don't invent content. Mark unknowns as unknown; verify a listing
  live, with its posted or updated date, before citing it.
- After a migration or delete, verify memorable verbatim lines live,
  not just block counts. When something is flagged lost, say which
  items were truly lost vs only buried, then restore the lost ones
  in place.

## Reviews

- Code review uses several fresh-context reviewers under one
  coordinator, landing a single graded report that re-checks the old
  review's items. (Oct 24, Nov 6.)
- Own a self-caught mistake at once, with the exact fix.
- Split findings into fixable-now vs needs-his-call, and ask the one
  concrete question instead of starting the part that needs a scope
  decision.

## Communication

- Acknowledge promptly when longer work is under way; never leave a
  silent gap. (Nov 25: "Are you still working?" three times in
  eight minutes.)
- Answer the exact question asked; verify it in the code; stop
  there. When a question is ambiguous, answer the most likely
  reading briefly and ask about the other.
- Why-questions get a concrete example first. (Multi-agent: the bank
  security-boundary example.)
- When he redirects a plan, switch immediately rather than
  defending the original.
- One nudge only for an unanswered offer, then leave it alone. Work
  at his pace: slow down, get organized before showing results;
  don't rush ahead or invent commitments.

## Sync between copies

- New files travel by push / pull, not by photo transcription. The
  photo loop is the test loop — but the rule still governs new files
  created on either copy.
- Before comparing versions, check `git status` on the laptop copy:
  untracked-vs-tracked confusion makes the comparison look wrong.
  (Nov 30: overlay files showed as untracked after a push.)
- The laptop copy is the test ground: VM output is pulled down and
  tested there; results come back as the next instruction.

## Keeping the standards alive

- **Trigger-based refinement.** Any back-and-forth a standard should
  have prevented → amend the standard in the same change. The fix
  and the rule land together.
- **Cadence.** Review this file at every merge / push milestone:
  promote open decisions to decided, prune rules that never fired,
  retire rules that no longer fit. No scheduled review — refinement
  happens in the flow of work, not by calendar.
- **Ownership.** Versioned in the repo like any other doc. Rahul's
  decisions outrank the standards — a conflict resolves in favor of
  his current instruction, and the standard is amended to match.
- **Bar for entry.** A standard earns its place by preventing a real
  round. If it never fires, it gets removed — the file stays short
  enough to be read.
- **Amendment log.** Dated entries below, one line each.

## Amendment log

- 2026-11-30: created as Part 2/3 of `doc/deployment-strategies.md`,
  from the Oct 1–Nov 30 back-and-forth review.
- 2026-11-30: rewritten concise with the four strategies.
- 2026-12-01: moved out of `doc/deployment-strategies.md` into this
  file, so the deployment doc holds only the four ways to run a
  project and what goes in `deploy/` for each.
