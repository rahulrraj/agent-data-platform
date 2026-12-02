# Platform Principles

> **Generic guideline.** Copy this file to a new project; replace only the project-specific values listed below.

Cross-cutting qualities for an agent platform: **cloud-agnostic**,
**resilient**, **multi-runtime**, **model-agnostic**, **observable**,
**guarded**, and **tested**.

Companion to `doc/guidelines/hexagonal-architecture.md` (which governs *structure* —
where code lives and what may depend on what). This doc governs *platform
qualities* — what the system must hold true regardless of where it runs or
which model answers.

## Contents

- [Project-specific values](#project-specific-values)
- [1. Cloud agnostic](#1-cloud-agnostic)
- [2. Resilient](#2-resilient)
- [3. Multiple runtimes](#3-multiple-runtimes)
- [4. Model agnostic](#4-model-agnostic)
- [5. Observability](#5-observability)
- [6. Guardrails](#6-guardrails)
- [7. Testing strategies](#7-testing-strategies)
- [Conformance checklist](#conformance-checklist)

## Project-specific values

The examples below are this project's; a new project replaces them
with its own names. Everything else in this file is the guideline.

- Port names: `ModelGateway`, `ConversationRepository`
- Composition-root factory: `composition.build_gateway()` (and
  `build_tool_deps()` for embeddings)
- Store settings: `CONVERSATION_STORE`, `SQLITE_PATH`
- Adapter tests: `tests/adapters/`
- Frameworks named in the checklist: Strands, LangGraph
- Read-only mode: `mode: read`, enforced by executors; row cap 50 per
  execution (HTTP opt-in to 500)
- Eval set: `evals/`, run via `python -m agent_api.evals`; discovery
  threshold 0.60 with margin 0.05, calibrated on live embeddings

## 1. Cloud agnostic

The platform runs on any cloud, or none. No cloud-provider SDKs, managed
services, or proprietary APIs in the core.

- **Container-first.** The `Dockerfile` is the deployment contract. Nothing in
  the codebase assumes AWS, GCP, or Azure.
- **12-factor config.** All settings come from environment variables, loaded
  once in `config/settings.py`. No baked-in endpoints, regions, or credentials.
- **State behind ports.** Anything that could become a managed service
  (conversation history today, vector memory tomorrow) sits behind a port.
  E.g. a conversation store with in-memory, SQLite, and Postgres adapters
  behind the same port; switching stores never touches services.
- **Portable tools first.** When a capability needs a backing service,
  evaluate the option that runs anywhere before any cloud-managed-only
  alternative. Database: Postgres first for relational data — it runs
  self-hosted or managed on every cloud. NoSQL the same way: a portable
  store first (e.g. MongoDB), not a single-cloud store (DynamoDB,
  Cosmos DB, Firestore). A cloud-only service needs a stated reason.
- **Ruled out:** provider SDK types outside `adapters/`, cloud-specific
  queues/caches wired directly into services, credentials fetched anywhere
  except through config.

## 2. Resilient

Failures are expected — models time out, networks blip. The platform degrades
in predictable ways instead of hanging or leaking internals.

- **Translate at boundaries.** Adapter failures become `ModelGatewayError`,
  services translate to `AgentServiceError`, controllers map to HTTP 502.
  Callers never see raw tracebacks or provider SDK exceptions.
- **Bound every outbound call.** Timeouts on model requests; `max_tokens`
  caps generation length (small models can otherwise ramble until the
  context window ends).
- **Retry transient failures** with exponential backoff and jitter, via
  `platform/retry.py`. Adapters classify their own transient errors; streams
  retry only before the first chunk is yielded.
- **Health with teeth.** `/api/health` is liveness; `/api/ready` is readiness
  (model reachable, store writable) for load balancers.
- **Stateless where it counts.** Gateways are stateless per call, so any
  instance can serve any request. History durability comes from the store
  adapter: in-memory (default, process-local), SQLite (survives restarts,
  single host), or Postgres (shared across instances for multi-instance
  deployments).

## 3. Multiple runtimes

One core, many entry points (hexagonal §8). The HTTP API is one
controller; a CLI, a chat widget backend, or a scheduled job are others —
all sharing `services/`, `domain/`, `ports/`, and `tools/` unchanged.

- **Rule:** a new runtime = a new controller + wiring in the composition
  root (`composition.py`; `main.py` is a thin CLI over
  `composition.build_app()`). Never duplicate the core, never bypass the
  service layer.
- Controllers stay thin: parse input, call the use case, map the result.
  All orchestration lives in services.

## 4. Model agnostic

The platform must not care which model answers — local, free-tier, or paid.

- **All model access goes through the model port.** Provider SDKs
  appear only in `adapters/`. Services and controllers never import them.
- **Tools are provider-neutral.** Tool functions are plain Python +
  `@tool` metadata; each adapter translates them into its runtime's tool
  format. No provider types in tool code.
- **Provider selection lives in exactly one place:** a single gateway
  factory in the composition root, driven by config. Adding a provider
  = new adapter + one branch in the composition root.
- **Prove it per provider.** Every model adapter gets an integration test
  against the real provider. A provider without a passing integration test is not supported.

## 5. Observability

The system must be diagnosable without leaking what it saw.

- **Traces and metrics are independent.** Either may be on while the
  other is off; neither depends on the other.
- **Content capture is off, enforced in code.** No prompts,
  completions, message content, row contents, parameter values, or
  bearer tokens in spans, logs, or metrics. A framework's default is
  not to be trusted here — re-check the default and the redaction on
  every upgrade.
- **Backend-agnostic export.** Standard OTLP over HTTP, configured by
  environment. No backend-specific code; a deployment-layer adapter
  bridges to backends that need signing.
- **Telemetry never fails startup or a request.** With no endpoint
  configured it is a strict no-op: no provider, no exporter, no
  network attempts.
- **Serverless flushes explicitly.** Background batching loses spans
  across freeze/thaw; flush per invocation.
- **Measure what the span carries.** Record token usage from the span
  that carries it — probe first, because two spans can carry the same
  usage and double-count. No per-model attribution unless the span
  carries a model id; no derived cost without supplied pricing.

## 6. Guardrails

What constrains the agent, and what is still only planned.

- **Enforced in code, not documented as intent.** A guardrail that
  lives only in a doc is a gap. Keep a catalog that marks each one
  enforced, partial, or planned — honestly; promote a row to
  enforced only when the enforcement exists in code or a running
  process.
- **Fail closed.** Missing auth configuration refuses to start; a
  disabled flag never silently beats a configured issuer.
- **Least privilege by default.** Data access is read-only, minimal
  columns, capped rows; the model supplies parameter values while
  queries and URLs stay fixed in reviewed configuration; service
  credentials are scoped down; secrets never live in the repo.
- **Identity binds the session.** Every session and turn is owned by
  its principal; a user sees only their own sessions.
- **Budgets bound the blast radius.** Input size, hops, tokens, and
  cost each get a cap. A cap that doesn't exist yet is a planned
  item, not a silent unlimited.
- **Audit what the agent did.** Discovery, execution, and auth
  decisions leave a record; without it, a bad run can't be
  reconstructed.

## 7. Testing strategies

The test pyramid lives in hexagonal §9 — test at the boundary that
owns the risk (domain pure, services with fake ports, adapters
against real systems, controllers at the boundary, architecture
rules enforced in CI). This section covers the behavior net on top
of it.

- **Keep a recorded eval set for behavior.** Golden cases +
  controls, runnable offline, green or red in seconds. A behavior
  change runs the set before it ships.
- **Frozen: never edit a case to make it pass** — fix the code. A
  deliberate behavior change updates the case in the same change,
  with the reason recorded.
- **Calibrate on real data.** Discovery thresholds are calibrated on
  live embeddings with a margin; re-calibrate when the embedding
  model changes.
- **A stubbed harness proves mechanics, not quality.** A hermetic
  run with a keyword stand-in proves the loop works; it says nothing
  about real ranking, value extraction, or embedding quality.
  Model-involved behavior still needs a live check the harness
  can't give.

## Conformance checklist

| Principle        | Status | Notes                                                                 |
| ---------------- | ------ | --------------------------------------------------------------------- |
| Cloud agnostic   | ✅     | No cloud SDKs; Dockerfile; env-only config; state behind ports;       |
|                  |        | portable tools first (Postgres first for relational)                   |
| Resilient        | ✅     | Error translation ✅; bounded calls ✅; retries with backoff ✅        |
|                  |        | (`platform/`); readiness probe ✅; SQLite store ✅ (durable, 1 host)   |
|                  |        | Postgres store ✅ (shared across instances, multi-instance ready)     |
| Multi-runtime    | ✅     | Controller seam exists; HTTP built, core untouched by design          |
| Model agnostic   | ✅     | Port + provider adapters × framework switch |
| Observability    | ✅     | Traces + metrics, content capture forced off, backend-agnostic;       |
|                  |        | live-backend verification still open                                  |
| Guardrails       | ◐      | Read-only + caps + session binding + fail-closed enforced; audit log, |
|                  |        | output filtering, token/cost budgets, input size cap, injection       |
|                  |        | handling, per-user roles planned                                      |
| Testing          | ✅     | Recorded eval set green; pyramid per hexagonal §9; discovery          |
| strategies       |        | threshold calibrated on live embeddings                               |

**Legend:** ✅ holds today · ◐ partially enforced · ❌ planned
