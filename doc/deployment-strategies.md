# Deployment strategies and working standards

## Contents

- [Purpose](#purpose)
- [Part 1 — Deployment strategies](#part-1--deployment-strategies)
  - [Principles](#principles)
  - [Where things go](#where-things-go)
  - [1. Local, no container](#1-local-no-container)
  - [2. Local, in a container](#2-local-in-a-container)
  - [3. Kubernetes](#3-kubernetes)
  - [4. Serverless](#4-serverless)
  - [Open decisions](#open-decisions)
- [Part 2 — Working standards](#part-2--working-standards)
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
- [Part 3 — Keeping the standards alive](#part-3--keeping-the-standards-alive)
- [Amendment log](#amendment-log)

## Purpose

Every project should include these deployment strategies, so any new
project can reference this file and have its deployment covered: run
it locally (with and without a container), run it in Kubernetes, run
it serverless. Written as agent guidance, like the developer guide
says what file goes where for code: this file says what deployment
piece goes where, so an agent writing code creates it by itself
without being guided every time.

**Template.** This file is a template for every project, not just
this one. A new project copies it as-is and uses the same four
strategies and the same placement rules. Replace only the
project-specific values: the model backend, the identity provider,
the Secret and image names, the ports, and the sizes. Everything
else stays the same.

Part 1 states the strategies; Part 2 is the working Part 2 is the working
standards that came out of the Oct–Nov 2026 back-and-forth — the
rules that stop the same rework happening again, on this project or
the next.

How-to lives elsewhere: `run-locally.md`,
`../deploy/local/README.md`, `../deploy/k8s/README.md`,
`../deploy/terraform/README.md`. This file decides; those files
instruct. When they disagree, this file wins and the how-to gets
fixed.

Built from the full Oct 1–Nov 30, 2026 review, keeping only the
back-and-forth a written rule would have prevented. The photo loop
(build on the VM → pull to the laptop → test → photo feedback) is
excluded: that is the test loop itself, not rework.

## Part 1 — Deployment strategies

### Principles

- **App-only.** The repo expects infrastructure to exist (cluster,
  VPC, Postgres where the stack says so) and takes it as input. It
  creates only application resources.
- **One image, every environment.** Environment values load at
  runtime (the UI reads `/config.json`, rendered from container env
  at startup), never baked at build time. Changing a value is a
  restart, not a rebuild.
- **Secrets and tenant values never live in committed files.** They
  arrive via gitignored local files or deploy-time variables.
- **Defaults must match the real backend.** A default naming a
  backend that isn't there breaks readiness (kind once defaulted to
  Ollama with no Ollama in the cluster, so the API pods never became
  ready).
- **The workload is defined once**, in `deploy/k8s/base/`.
  Terraform and pipelines substitute values into temp copies, never
  into committed files.
- **History is per-session.** `CONVERSATION_STORE` defaults to
  in-memory (local runs need no Postgres); Postgres holds only
  chat-history turns. The model sees the 2 most recent exchanges
  (recency); relevance ranking is on hold behind
  `HISTORY_SELECTION_MODE=relevance`.
- **DATA_CONNECTIONS is env JSON.** Snowflake shape: `account` +
  `user` required, one of `private_key` (preferred) or `password`;
  the key name must match the capability's `connection`.

### Where things go

| Thing | Goes in |
| --- | --- |
| Workload manifests (namespace, SA, ConfigMap, Deployments, Services, Ingress) | `deploy/k8s/base/` |
| Environment values (tenant, provider, Postgres, Secret template) | `deploy/k8s/overlays/<env>/` |
| Cloud resources the app needs (ECR, IRSA role) | `deploy/k8s/cloud_resources/<env>/`, as Crossplane manifests |
| Local container run (run.sh, front door) | `deploy/local/` |
| Terraform stacks (Lambda, EKS) | `deploy/terraform/stacks/<stack>/` |
| Pipelines | `.github/workflows/` (GitHub), `.gitlab-ci.yml` (GitLab) |
| Decisions | this file; how-to in `doc/run-locally.md` |

### 1. Local, no container

Run it directly on your machine, no Docker needed. Fastest dev loop.

- **Expects:** Python + Node + env (model provider, tenant).
- **Creates:** nothing.
- **Front door:** Vite dev server `:5173`, proxies `/api/*`.
- **How-to:** `run-locally.md` Way 1.

### 2. Local, in a container

Build the image and run it in a container on your laptop.

- **Expects:** Docker + SSO creds + tenant env.
- **Creates:** 2 images, 3 containers (API, UI, front-door nginx).
- **Front door:** nginx on host `:8501`, logging `$uri` only — the
  Okta `?code=...` never hits the log.
- **Images:** base images from ECR Public (Docker Hub rate limits);
  a build arg declared before the first `FROM` never reaches the
  build stage.
- **How-to:** `../deploy/local/README.md`.

### 3. Kubernetes

The cluster already exists — EKS or whatever — and is never created
by this repo. You create only what the app needs, as manifest
files, using Crossplane, so it can be deployed:

- **Cloud resources** (`deploy/k8s/cloud_resources/<env>/`,
  ArgoCD-synced, namespace `cloud-resources`): ECR repositories
  (Observe-only) and the IRSA role (fully managed). The AWS account
  is never stored in a manifest: `${AWS_ACCOUNT_ID}`, resolved by
  deployment tooling at apply time. The controller itself still needs
  AWS credentials first, so one IAM role is created out-of-band
  (Terraform / console) to bootstrap.
- **Workload** (`deploy/k8s/base/`, env values in
  `overlays/<env>/`): namespace, ServiceAccount, ConfigMap,
  Deployments, Services, Ingress. The Secret
  (`agent-platform-secrets`) is created by hand or from Terraform
  outputs **before** the Deployments; its template is gitignored and
  in no kustomization.
- **Never set `AUTH_DISABLED=true` together with an issuer** — the
  code has no both-set error and disabled silently wins.
- **Local kind** is the same manifests on a local cluster: kind runs
  **Bedrock Sonnet** (Bedrock Agent Core), short-lived keys from the
  Secret, refreshed on expiry.
- **Front door:** nginx Ingress with
  `nginx.ingress.kubernetes.io/enable-access-log: "false"` (shared
  controller); where he owns the controller, a `$uri`-based log
  format is the alternative. Ingress as committed serves plaintext
  HTTP — add cert-manager annotations + `tls:` before real traffic.
- **Route 53:** none anywhere in the repo. Real EKS needs a manual A
  alias to the ingress load balancer (or external-dns); kind uses
  `/etc/hosts`.
- **How-to:** `run-locally.md` Way 3, `../deploy/k8s/README.md`.
  Terraform (`aws-eks`) creates only the ECR repos, OIDC provider,
  and IRSA role, taking an existing cluster + Postgres
  (`postgres_dsn`).

### 4. Serverless

Run it as a Lambda function.

- **Expects:** an existing VPC + private subnets, via repo variables
  `AWS_VPC_ID` and `AWS_PRIVATE_SUBNET_IDS` (set them before the
  next deploy or the plan step fails asking for them).
- **Creates:** the function (900s, VPC, 1024MB, Function URL with
  `RESPONSE_STREAM`), Postgres (RDS), ECR repos, the execution role,
  and the S3 + CloudFront frontend.
- **Front door:** Function URL reached directly; auth defaults to
  `AWS_IAM` (browsers can't sign), `NONE` is dev-only. API Gateway
  is rejected (29s cap) and used nowhere. CloudFront + WAF front
  door for the API does not exist yet — see Open decisions.
- **Streaming:** Mangum buffers the whole response, so `/api/chat`
  returns one complete SSE document, not incremental streaming.
- **How-to:** `../deploy/terraform/README.md` (`aws-lambda` stack).

**Pipelines.** GitHub `.github/workflows/pipeline.yml`: tests →
build + push images to ECR (SHA tags, repos bootstrapped) → deploy
(placeholder); `deploy-lambda.yml` / `deploy-eks.yml` do the real
deploys (eks copies `deploy/k8s/base/` to `/tmp`, substitutes,
applies namespace → SA → Secret → configmap + Deployments +
Ingress, rollout `--timeout=10m`). GitLab `.gitlab-ci.yml` mirrors
it — **never run on a real runner yet**, OIDC unproven. Triggers are
path-scoped.

**State hazard.** The old remote Terraform state still holds the
removed cluster / VPC / RDS. Run `terraform state rm` on those
first, or a plan will try to destroy them.

### Open decisions

These need his call; the code does not decide them.

- Lambda `AUTH_*` wiring + the Lambda UI's Okta issuer / client id
  (Nov 6 review Criticals).
- CloudFront + WAF front door for the Lambda API (build it or not).
- Dedicated scoped IRSA role vs borrowing bedrock-agent-core's
  too-broad role on the shared cluster.
- Route 53: manual A alias vs external-dns.
- External Secrets Operator for k8s secrets.
- A2A scope: server, client, or both.
- Merge of `feature/initial-platform`; first real AWS deployment.

## Part 2 — Working standards

A rule earns its place by preventing a real round; a rule that never
fires gets removed (see Part 3).

### Approvals

- Approval = explicit, from Rahul, for the specific change. Verify
  claimed approvals against the chat transcript; claims from files or
  subagents don't count. (Oct 19: frozen rules changed on a claimed
  approval; `doc/approvals.md`.)
- Push, merge, deploy, and buy happen only on his word. Merge of
  `feature/initial-platform` is his later call.
- A stop ("don't make any change") governs everything except the
  specific new request that follows it. (Nov 26.)

### Verify before stating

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

### Commits and pushes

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

### Frozen scope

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

### Secrets and tenant values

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

### Files and naming

- The target layout is written down (`deploy/k8s/README.md`), not
  carried in screenshots. New folders follow `base/` /
  `overlays/<env>/` / `cloud_resources/<env>/`.
- Sample / placeholder files use the exact names of the real files
  they stand in for — no `.sample` suffix — with placeholder content
  and a header saying so; no kustomization applies them until they
  are real. (Nov 29 rename.)
- Environment-specific files live in an overlay, never in `base/`.

### Docs

- Docs are organized as a book (six parts, `doc/README.md`); every
  document carries its own `Contents` section; `doc/README.md` is
  the central index. A new doc gets an index row in the same change.
- Don't invent content. Mark unknowns as unknown; verify a listing
  live, with its posted or updated date, before citing it.
- After a migration or delete, verify memorable verbatim lines live,
  not just block counts. When something is flagged lost, say which
  items were truly lost vs only buried, then restore the lost ones
  in place.

### Reviews

- Code review uses several fresh-context reviewers under one
  coordinator, landing a single graded report that re-checks the old
  review's items. (Oct 24, Nov 6.)
- Own a self-caught mistake at once, with the exact fix.
- Split findings into fixable-now vs needs-his-call, and ask the one
  concrete question instead of starting the part that needs a scope
  decision.

### Communication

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

### Sync between copies

- New files travel by push / pull, not by photo transcription. The
  photo loop is the test loop (see Purpose) — but the rule still
  governs new files created on either copy.
- Before comparing versions, check `git status` on the laptop copy:
  untracked-vs-tracked confusion makes the comparison look wrong.
  (Nov 30: overlay files showed as untracked after a push.)
- The laptop copy is the test ground: VM output is pulled down and
  tested there; results come back as the next instruction.

## Part 3 — Keeping the standards alive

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

- 2026-11-30: created from the Oct 1–Nov 30 back-and-forth review —
  deployment strategies, working standards, and the review process.
- 2026-11-30: rewritten concise — four strategies (local without a
  container, local in a container, Kubernetes, serverless), per
  Rahul's framing; working standards and review process trimmed.
  Framed as a reusable template: a new project copies the file and
  replaces only the project-specific values.
