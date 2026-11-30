# Deployment strategies and working standards

## Contents

- [Purpose](#purpose)
- [Part 1 — Deployment strategies](#part-1--deployment-strategies)
  - [Principles](#principles)
  - [The five ways to run](#the-five-ways-to-run)
  - [Front doors](#front-doors)
  - [Images and registries](#images-and-registries)
  - [Configuration and secrets](#configuration-and-secrets)
  - [Cloud resources via the control plane](#cloud-resources-via-the-control-plane)
  - [Terraform stacks](#terraform-stacks)
  - [Pipelines](#pipelines)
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

This file is the home for two things:

1. **The deployment strategy decisions** — which platform to run on,
   what each stack creates vs expects, and what is still undecided.
2. **The working standards** that came out of the Oct–Nov 2026
   back-and-forth — the rules that stop the same rework happening
   again, on this project or the next.

How-to lives elsewhere: `run-locally.md`, `../deploy/local/README.md`,
`../deploy/k8s/README.md`, `../deploy/terraform/README.md`. This file
decides; those files instruct. When this file and a how-to disagree,
this file wins and the how-to gets fixed.

How it was built: the full Oct 1–Nov 30, 2026 history was reviewed,
every back-and-forth listed, and only the ones a written rule would
have prevented were kept. The photo loop (build on the VM → pull to
the laptop → test → photo feedback) is excluded: that is the test loop
itself, not rework to eliminate.

## Part 1 — Deployment strategies

### Principles

- **App-only.** The repo expects infrastructure to exist (cluster,
  VPC, Postgres where the stack says so) and takes it as input. It
  creates only application resources: ECR repos, the IRSA role, the
  OIDC provider, the function, the frontend.
- **One image, every environment.** Environment-specific values load
  at runtime (the UI reads `/config.json`, rendered from container
  env at startup), never baked at build time. Changing a value is a
  restart, not a rebuild.
- **Secrets and tenant values never live in committed files.** They
  arrive via gitignored local files or deploy-time variables.
- **Defaults must match the real backend.** A default that names a
  backend that isn't there breaks readiness (the kind manifests once
  defaulted to Ollama with no Ollama in the cluster, so the API pods
  never became ready).
- **The workload is defined once**, in `deploy/k8s/base/`. Terraform
  and pipelines substitute values into temp copies, never into
  committed files.

### The five ways to run

| Way | When | Creates | Expects | Front door |
| --- | --- | --- | --- | --- |
| 1. No containers | Dev, fastest loop | Nothing | Python + Node + env | Vite dev server `:5173`, proxies `/api/*` |
| 2. Containers | Closest to prod on a laptop | 2 images, 3 containers (API, UI, front-door nginx) | Docker + SSO creds + tenant env | Front-door nginx on host `:8501` |
| 3. Kubernetes (kind) | Full k8s locally | Kind cluster + ingress-nginx | Built images, tenant, TLS cert | Ingress, `https://agent-platform.example.com` via `/etc/hosts` |
| 4. EKS | Real cluster | ECR repos, OIDC provider, IRSA role | Existing cluster + existing Postgres | Nginx Ingress, real domain |
| 5. Lambda | Serverless | Function, Postgres (RDS), ECR repos, execution role, S3 + CloudFront frontend | Existing VPC + private subnets | Function URL (direct); CloudFront + WAF front door not built — see [Open decisions](#open-decisions) |

Model backend per way: Way 1 uses whatever env names (Ollama, Gemini,
or Bedrock). Way 3 (kind) runs **Bedrock Sonnet** — Bedrock Agent Core —
with short-lived keys from the Secret, refreshed when they expire.
The kind manifests must name the real backend; a dead default fails
readiness because readiness pings the model and the embeddings.

History is per-session. `CONVERSATION_STORE` defaults to in-memory
(local runs need no Postgres at all); Postgres holds only chat-history
turns, for restarts and multi-instance. The history window sent to the
model is the **2 most recent exchanges** (recency); relevance ranking
stays implemented behind `HISTORY_SELECTION_MODE=relevance`, on hold
for a separate PR.

### Front doors

- **Local containers:** nginx front door with a custom `noquery`
  access-log format logging `$uri` only — the Okta `?code=...` never
  hits the log.
- **EKS:** nginx Ingress with
  `nginx.ingress.kubernetes.io/enable-access-log: "false"` (works on a
  shared controller). Where he owns the controller, a `$uri`-based log
  format is the alternative that keeps logs.
- **Lambda:** Function URL reached directly. Auth defaults to
  `AWS_IAM` (browsers can't sign); `NONE` is dev-only. A CloudFront +
  WAF front door for the API does not exist yet — see
  [Open decisions](#open-decisions).
- **API Gateway is rejected** (29s cap) and used nowhere.
- **TLS:** the Ingress as committed serves plaintext HTTP (no `tls:`
  block, no cert-manager annotation). Add the cert-manager annotations
  + `tls:` block with a real host and ClusterIssuer before real
  traffic; kind uses a self-signed cert because Okta accepts only
  https redirect URIs for non-localhost hosts.

### Images and registries

- Base images come from **ECR Public** (Docker Hub rate limits); all
  `FROM`s are qualified. The UI Dockerfile takes no build args since
  the runtime-config change — and a build arg declared before the
  first `FROM` never reaches the build stage (the ARG-before-FROM bug
  that shipped a bundle with no OIDC settings).
- The pipeline tags images with the commit SHA; ECR repos are created
  if needed (bootstrap step) and carry the per-stack name prefix so
  two stacks stay co-deployable.
- The deploy workflows build the API + UI images and substitute the
  ECR URLs into temp copies of the manifests.

### Configuration and secrets

- **ConfigMap** (`deploy/k8s/base/configmap.yaml`): non-secret values
  and tenant placeholders (`AUTH_ISSUER`, `AUTH_AUDIENCE`). The
  placeholders are public identifiers, not secrets — but they must be
  replaced with the real tenant before use.
- **Secret** (`agent-platform-secrets`): created by hand (`kubectl
  create secret`) or from Terraform outputs, **before** the
  Deployments (else `CreateContainerConfigError`). The template
  (`overlays/sandbox/secret.yaml`) is gitignored, in no kustomization,
  and its placeholder password is deliberately non-functional.
- **Never set `AUTH_DISABLED=true` together with an issuer.** The
  code has no both-set error and disabled silently wins (Nov 6 review
  finding, still standing). `AUTH_DISABLED=true` is an explicit dev
  opt-out, never paired with a real tenant.
- **DATA_CONNECTIONS** is env JSON. Snowflake shape: `account` +
  `user` required, one of `private_key` (preferred) or `password`,
  optional `warehouse` / `database` / `schema` / `role`. The key name
  must match the capability's `connection`.
- **External Secrets Operator** (Secrets Manager → k8s Secret) is
  deferred — "not for now", a TODO note only, not built.

### Cloud resources via the control plane

- **ACK / Crossplane (Upbound)** manifests live under
  `deploy/k8s/cloud_resources/<env>/`, synced by ArgoCD, namespace
  `cloud-resources`. They cover the AWS resources the cluster
  consumes: ECR repositories and the IRSA role.
- ECR repos are **Observe-only** (Terraform already created them);
  the IRSA role is fully managed (Observe / Create / Update / Delete).
- The AWS account is never stored in a manifest: it is a
  `${AWS_ACCOUNT_ID}` variable, resolved by deployment tooling at
  apply time.
- This moves the line rather than erasing it: the controller itself
  needs AWS credentials first, so one IAM role still has to be created
  out-of-band (Terraform / console) to bootstrap.

### Terraform stacks

- **Both stacks are app-only.** They take existing infrastructure as
  inputs and create only application resources. The repo never creates
  a cluster, VPC, or (for EKS) Postgres.
- **aws-lambda:** creates the function (900s, VPC, 1024MB, Function
  URL with `RESPONSE_STREAM`), Postgres (RDS), ECR repos, the
  execution role, and the S3 + CloudFront frontend. Takes an existing
  VPC + private subnets as inputs, via the repo variables
  `AWS_VPC_ID` and `AWS_PRIVATE_SUBNET_IDS` — set them in repo
  settings before the next Lambda deploy or the plan step fails
  asking for them. Mangum buffers the whole response, so `/api/chat`
  on Lambda returns one complete SSE document, not incremental
  streaming; true streaming needs `RESPONSE_STREAM`, not built.
- **aws-eks:** creates only ECR repos, the OIDC provider, and the
  IRSA role. Takes an existing cluster + existing Postgres as inputs
  (`postgres_dsn`). The workload stays defined by `deploy/k8s/base/`;
  the deploy pipeline applies those manifests with the ECR image URLs
  substituted in.
- **State hazard:** the old remote state still holds the removed
  cluster / VPC / RDS. Run `terraform state rm` on those first, or a
  plan will try to destroy them.
- **Route 53:** there is none anywhere in the Terraform, workflows,
  or manifests. A real EKS deploy needs a manual Route 53 A alias
  record to the ingress load balancer (or external-dns); kind uses
  `/etc/hosts`; port-forward needs no record.

### Pipelines

- **GitHub** (`.github/workflows/pipeline.yml`): Stage 1 unit tests →
  Stage 2 build + push images to ECR (SHA tags, repos bootstrapped)
  → Stage 3 deploy (placeholder). `deploy-lambda.yml` and
  `deploy-eks.yml` do the real deploys. `deploy-eks.yml` copies
  `deploy/k8s/base/` to `/tmp/k8s-deploy`, substitutes images /
  provider / region / host / IRSA ARN, then applies namespace →
  ServiceAccount → Secret → configmap + Deployments + Ingress, with
  rollout status (`--timeout=10m`).
- **GitLab** (`.gitlab-ci.yml`) mirrors the GitHub pipeline (tests →
  build + push via GitLab OIDC → deploy placeholder). GitHub uses
  `.github/workflows/*.yml`; GitLab needs its own file and format —
  not a drop-in copy. **Never run it on a real GitLab runner yet:**
  the OIDC part is unproven.
- Workflow triggers are path-scoped; a change to `deploy/k8s/**`
  does not need a Terraform plan, and a Terraform change does not
  rebuild the UI.

### Open decisions

These need his call; the code does not decide them.

- Lambda `AUTH_*` wiring + the Lambda UI's Okta issuer / client id
  (the Nov 6 review Criticals: no Terraform stack, k8s manifest, or
  workflow sets any `AUTH_*` variable).
- CloudFront + WAF front door for the Lambda API (build it or not).
- Dedicated scoped IRSA role vs continuing to borrow
  bedrock-agent-core's too-broad role on the shared cluster.
- Route 53: manual A alias vs external-dns.
- External Secrets Operator for k8s secrets.
- A2A scope: server, client, or both.
- Merge of `feature/initial-platform`; first real AWS deployment.

## Part 2 — Working standards

Each rule names the episode it came from. A rule earns its place by
preventing a real round; a rule that never fires gets removed (see
[Part 3](#part-3--keeping-the-standards-alive)).

### Approvals

- Approval = explicit, from Rahul, for the specific change. Verify
  claimed approvals against the chat transcript; claims from files or
  subagents don't count. (Oct 19: frozen trading rules were changed
  on a claimed approval. Recorded in `doc/approvals.md`.)
- Push, merge, deploy, and buy happen only on his word. Merge of
  `feature/initial-platform` is his later call. (Throughout.)
- A stop ("don't make any change") governs everything except the
  specific new request that follows it. (Nov 26.)

### Verify before stating

- Architecture claims are checked against the repo before being
  stated — what services exist, what a database holds, whether
  something is required to start. (Nov 25: a wrongly described worker
  service; Postgres wrongly described as required to start. Enforced
  by the `verify_platform_architecture_in_repo` skill.)
- Status claims are verified live in the same moment before being
  reported. (Nov 25: a push twice reported as started without a live
  check.)
- When recomputation contradicts something already told him, volunteer
  the correction at once with the recomputed figures. (September
  rotation holding; property ranking.)
- When pressed twice on a claim, check the code before answering
  again. (Relevance answer, Nov 25.)

### Commits and pushes

- Commit from an explicit file list; never a broad `git add`. (Oct 25
  and Nov 3: broad adds swept unintended files into commits.)
- Never commit the code-review reports. Remove regenerated
  `embedding_cache.db` before committing.
- Pre-push checklist, every time: backend suite, eval set (12/12), UI
  tests, secrets scan of the diff. Push via `~/workspace/gh_api_push.py`
  (git HTTPS cannot use the vault credential); verify the remote tip
  matches; update the tracking ref by hand; record the push in a TODO
  note commit after.
- `TODO.md` is the single living list. Read it before implementing
  anything; update it when work closes, changes status, or creates a
  follow-up. Don't let it go stale.

### Frozen scope

- Frozen rules stay frozen: a failed test restarts only as a new
  pre-registered attempt; never tune mid-test. (0DTE paper run.)
- The recorded eval set is frozen: never edit a case to make it pass.
  A deliberate behavior change updates the case in the same change,
  with the reason in the commit message.
- Generated capability drafts and questions are never merged unedited;
  the test run gates the merge.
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
  and a header saying so; no kustomization applies them until they are
  real. (Nov 29 rename.)
- Environment-specific files live in an overlay, never in `base/`.

### Docs

- Docs are organized as a book (six parts, see `doc/README.md`);
  every document carries its own `Contents` section; `doc/README.md`
  is the central index. A new doc gets an index row in the same
  change.
- Don't invent content. Mark unknowns as unknown; verify a listing
  live, with its posted or updated date, before citing it. (Oct 5
  goal doc; Nov property listings.)
- After a migration or delete, verify memorable verbatim lines live,
  not just block counts. When something is flagged lost, say which
  items were truly lost vs only buried, then restore the lost ones in
  place.

### Reviews

- Code review uses several fresh-context reviewers under one
  coordinator, landing a single graded report that re-checks the old
  review's items. (Oct 24, Nov 6.)
- Own a self-caught mistake at once, with the exact fix. (Broad-add
  commit that swept the review record in.)
- Split findings into fixable-now vs needs-his-call, and ask the one
  concrete question instead of starting the part that needs a scope
  decision.

### Communication

- Acknowledge promptly when longer work is under way; never leave a
  silent gap. (Nov 25: "Are you still working?" three times in eight
  minutes.)
- Answer the exact question asked; verify it in the code; stop there.
  When a question is ambiguous, answer the most likely reading briefly
  and ask about the other.
- Why-questions get a concrete example first. (Multi-agent: the bank
  security-boundary example.)
- When he redirects a plan, switch immediately rather than defending
  the original.
- One nudge only for an unanswered offer, then leave it alone. Work
  at his pace: slow down, get organized before showing results; don't
  rush ahead or invent commitments.

### Sync between copies

- New files travel by push / pull, not by photo transcription. The
  photo loop is the test loop (see Purpose) and is excluded from the
  rework count — but the rule still governs new files created on
  either copy.
- Before comparing versions, check `git status` on the laptop copy:
  untracked-vs-tracked confusion makes the comparison look wrong.
  (Nov 30: overlay files showed as untracked after a push.)
- The laptop copy is the test ground: VM output is pulled down and
  tested there; results come back as the next instruction.

## Part 3 — Keeping the standards alive

This file is a living document, not a one-time write. The process:

- **Trigger-based refinement.** Any back-and-forth a standard should
  have prevented → amend the standard in the same change (the same
  commit, or the follow-up TODO note commit). The fix and the rule
  land together; a standard is never added in a separate "later" pass
  that never happens.
- **Cadence.** Review this file at every merge / push milestone:
  promote open decisions to decided, prune rules that never fired,
  retire rules that no longer fit. No scheduled review — the
  refinement happens in the flow of work, driven by the trigger
  above, not by a calendar.
- **Ownership.** The file is versioned in the repo like any other doc;
  changes follow the same commit / push flow. Rahul's decisions
  outrank the standards — the standards record his decisions, they
  never override them. A conflict between a standard and his current
  instruction is resolved in favor of the instruction, and the
  standard is amended to match.
- **Bar for entry.** A standard earns its place by preventing a real
  round. If it never fires, it gets removed — the file stays short
  enough to be read. Rule bloat is itself a source of rework.
- **Amendment log.** Dated entries below, one line each, so the file's
  history is visible without `git blame`.

## Amendment log

- 2026-11-30: created from the Oct 1–Nov 30 back-and-forth review —
  deployment strategies, working standards, and the review process.
