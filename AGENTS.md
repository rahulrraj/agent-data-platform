# AGENTS.md

Repo-specific notes for working in this codebase. (General workspace
conventions live in `~/AGENTS.md`.) This file is for the machine: it
points at the strategy documents that decide how work is done. It does
not describe how the code is written — read the code for that.

## Before implementing anything

Read `TODO.md` first. It is the living list of follow-ups, planned gaps,
and blocked verifications. Review it when adding any implementation,
and update it when your change closes an item, changes its status, or
creates a new follow-up. Don't let it go stale.

Strategies to read before the work they govern:

- Deployment strategies: `doc/deployment-strategies.md` — the four
  ways to run a project and what goes in `deploy/` for each. Read the
  relevant part before deploying or touching deployment wiring.
- Working standards: `doc/working-standards.md` — the rules that
  prevent rework, and how they are reviewed and refined. When a
  back-and-forth shows a gap in it, amend it in the same change (see
  its Keeping the standards alive section).
- Documentation strategies: `doc/documentation-strategies.md`. Read
  it before writing or restructuring a document — it decides what goes
  where in the book, and how a new document is shaped.
- Structure rules: `doc/hexagonal-architecture.md` (layers, ports,
  dependency directions) and `doc/platform-principles.md` (platform
  qualities). Read them before changing code structure, adding a tool,
  provider, or framework.
- Detail: `doc/developer-guide.md` (layout, tool/provider conventions,
  operations, sandbox quirks).

## Project skills

Reusable workflows live in `skills/`, colocated with the repo
(Claude-Code-style). They are NOT indexed by `muse.skill_search` — read the
SKILL.md directly when the task matches:

- `skills/capability-generator/` — draft capability YAML from a
  Swagger/OpenAPI spec: generate, review as user needs, merge, test.
