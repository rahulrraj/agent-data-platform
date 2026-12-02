# Documentation strategies

> **Generic guideline.** Copy this file to a new project; replace only the project-specific values listed under [Template](#template).

## Contents

- [Purpose](#purpose)
- [The two kinds of document](#the-two-kinds-of-document)
- [The book](#the-book)
- [Where things go](#where-things-go)
- [Rules](#rules)
- [Template](#template)
- [Amendment log](#amendment-log)

## Purpose

Every project needs two kinds of documents, and they serve different
readers. This file decides how documents are shaped, so an agent
writing a document in a new project creates it the same way without
being guided every time. It is the companion to
`doc/guidelines/deployment-strategies.md`: that file is the template for deployment
decisions, this one is the template for documents.

## The two kinds of document

- **AGENTS.md — for the machine.** Strategy pointers only: TODO first,
  deployment strategies, documentation strategies, structure rules,
  skills. It never restates how the code is written — the machine reads
  the code. A rule earns its place there only if the machine cannot
  derive it from the code.
- **The book README — for people.** The root README is a short cover:
  what the project is, a quick start, and a chapter map. The detail
  lives in chapter files under `doc/`. No giant single file: when a
  chapter grows past what one sitting covers, split it.

## The book

Six parts, in order. A reader goes straight through, or jumps to a
chapter from the index (`doc/README.md`).

| Part | What it holds | Start here |
| --- | --- | --- |
| 1 — What the system is | Overview, how a question is answered, capability discovery | `doc/overview.md` |
| 2 — Orientation / architecture | Layers, framework/model switching, resilience, structure rules | `doc/guidelines/hexagonal-architecture.md` |
| 3 — Running it locally | No containers, containers, Kubernetes (kind), Lambda | `doc/guidelines/deployment-strategies.md` |
| 4 — Building on it | Capabilities, generator skill, evals, developer guide, observability | `doc/data-capabilities.md` |
| 5 — Deploying it | Deployment strategies, k8s manifests, Terraform stacks, Lambda | `doc/guidelines/deployment-strategies.md` |
| 6 — Reference | Lifecycle, guardrails, approvals, configuration, API, ADRs | `doc/configuration.md` |

## Where things go

| Thing | Goes in |
| --- | --- |
| New overview content (what the system is, how it answers) | `doc/overview.md` |
| Running it (no containers, containers, kind, Lambda) | `doc/guidelines/deployment-strategies.md` — the minimum four ways; steps live in the `deploy/` READMEs |
| Building on it (capabilities, evals, contributor guide) | `doc/data-capabilities.md`, `doc/evals.md`, `doc/developer-guide.md` |
| Observability (tracing, metrics) | `doc/observability.md` |
| Deploying it (strategies, manifests, Terraform) | `doc/guidelines/deployment-strategies.md`, `deploy/k8s/README.md`, `deploy/terraform/README.md` |
| Configuration (env vars) | `doc/configuration.md` |
| API (endpoints, errors, auth) | `doc/api.md` |
| Decisions | `doc/adr/NNNN-short-name.md` — appendix, never renumber |
| Process (lifecycle, guardrails, approvals) | `doc/agent-lifecycle.md`, `doc/guardrails.md`, `doc/approvals.md` |
| Review records | Frozen, unedited, uncommitted by design |

## Rules

- One fact, one place. Never put the same information in two
  documents — the second copy drifts. A document that needs
  another's fact points at it (file + section); it does not restate
  it.
- Every document carries its own `Contents` section at the top.
- `doc/README.md` is the central index. A new document gets an index
  row in the same change.
- Don't invent content. Mark unknowns as unknown; verify a listing
  live, with its posted or updated date, before citing it.
- The canonical deployment doc holds the steps for the four ways to
  run it; reference docs hold only detail specific to their own
  artifact and point back to it. When a reference doc and the
  canonical doc disagree, the canonical doc wins and the reference
  gets fixed.
- After a move or split, check every link and anchor. A moved section
  keeps its content verbatim.
- Frozen records (code reviews) are never edited and never committed.
- Keep a document short enough to be read. The root README stays a
  cover; a chapter that outgrows one sitting gets split.

## Template

Copy this file into a new project. Keep the two kinds and the six
parts. Replace only the project-specific values: the project name, the
chapter start-here files, the ADR numbers.

## Amendment log

- 2026-11-30: created — two document kinds, the six-part book, where
  things go, and the rules, per Rahul's voice-call framing.
- 2026-12-01: Part 3 (running it) now points at
  `doc/guidelines/deployment-strategies.md` — the four ways live in one place
  with their steps; the rules now say the canonical doc holds the
  steps and reference docs point back to it.
- 2026-12-02: one fact, one place — never put the same information
  in two documents; point, don't restate. The developer guide no
  longer restates the hexagonal rules; it points at them and lists
  only this repo's concrete inventory.
