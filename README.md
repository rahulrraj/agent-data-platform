# Agent Data Platform

An agent platform: one HTTP API that invokes an AI agent, a React chat UI,
and a registry that connects the agent to organization data (Snowflake,
SQL Server, REST APIs) discovered at runtime. Switch the agent framework
(Strands / LangGraph) and the model (Ollama / Gemini) with env vars — the
service never knows which is running. The agent answers questions with tools,
including organization data discovered by meaning from the capability registry.

Read it straight through like a book: what the system is, how it is
put together, how to run it, how to build on it, how to deploy it —
with the reference material at the end. The full index is
[`doc/README.md`](doc/README.md).

## Contents

*Part 1 — What the system is*

- [System overview](#system-overview)
- [How a question is answered](#how-a-question-is-answered)
- [How data capabilities are discovered and run](#how-data-capabilities-are-discovered-and-run)

*Part 2 — Orientation / architecture*

- [Layers and dependency rules](#layers-and-dependency-rules)
- [Switching framework and model](#switching-framework-and-model)
- [Resilience](#resilience)

*Part 3 — Running it locally*

- [Run it](#run-it)
- [Run with Docker (local containers)](#run-with-docker-local-containers)
- [Web UI](#web-ui)

*Part 4 — Building on it*

- [Observability (OTLP tracing and metrics, ADR 0009)](#observability-otlp-tracing-and-metrics-adr-0009)
- [Evals](#evals)

*Part 5 — Deploying it*

- [Deploy on Kubernetes](#deploy-on-kubernetes)
- [Run on AWS Lambda](#run-on-aws-lambda)
- [Pipelines](#pipelines)

*Part 6 — Reference*

- [Configure](#configure)
- [API](#api)
- [Project map](#project-map)
- [Docs](#docs)
- [Principles in one line each](#principles-in-one-line-each)

**Part 1 — What the system is.**

## System overview

```mermaid
flowchart TB
    Browser([User in browser<br/>src/ui — React chat]) --> HTTP["<b>controllers/http.py</b><br/>POST /api/ask · POST /api/chat (SSE)<br/>GET /api/health · GET /api/ready"]
    HTTP --> Svc["<b>services/ask_agent.py</b><br/>AskAgentService — the 'ask the agent' use case"]
    Svc --> CR["ports/<b>ConversationRepository</b><br/>load · save · ping"]
    Svc --> MG["ports/<b>ModelGateway</b><br/>generate · stream · ping"]
    CR --> CRA["adapters/<br/>InMemoryConversationRepository<br/>SqliteConversationRepository"]
    MG --> FW{"AGENT_FRAMEWORK"}
    FW -- strands --> SB["<b>strands_base.py</b><br/>Strands agent loop · retries<br/>Strands events → StreamChunk"]
    FW -- langgraph --> LB["<b>langgraph_base.py</b><br/>LangGraph ReAct loop · retries<br/>LangChain events → StreamChunk"]
    SB --> PV1{"AGENT_MODEL_PROVIDER"}
    LB --> PV2{"AGENT_MODEL_PROVIDER"}
    PV1 -- ollama --> SO["OllamaModelGateway"]
    PV1 -- gemini --> SG["GeminiModelGateway"]
    PV2 -- ollama --> LO["LangGraphOllamaGateway"]
    PV2 -- gemini --> LGG["LangGraphGeminiGateway"]
    SO & SG & LO & LGG --> Tools["<b>tools/</b> — one folder per plugin<br/>calculate · get_current_time · word_count<br/>discover_capability · execute_capability"]
    Tools --> CAP["ports/<b>CapabilityRepository</b><br/>reads registry/capabilities.yaml"]
    Tools --> EXE["ports/<b>CapabilityExecutor</b><br/>one adapter per kind"]
    EXE --> K{"kind"}
    K -- snowflake --> K1["SnowflakeCapabilityExecutor"] --> SF[(Snowflake)]
    K -- sqlserver --> K2["SqlServerCapabilityExecutor"] --> SS[(SQL Server)]
    K -- http --> K3["HttpCapabilityExecutor"] --> RA[(REST API)]
```

## How a question is answered

```mermaid
sequenceDiagram
    participant U as User
    participant H as HTTP controller
    participant S as AskAgentService
    participant R as ConversationRepository
    participant G as ModelGateway
    participant M as Model

    U->>H: POST /api/ask with message + session_id
    H->>S: ask(session_id, message)
    S->>R: load(session_id)
    R-->>S: Conversation(history)
    S->>G: generate(conversation)
    G->>M: system prompt + history + tools
    M-->>G: tool_call calculate(expression="6 * 7")
    G->>G: run tool, feed result back
    M-->>G: final text
    G-->>S: Turn(text, tool_uses)
    S->>R: save(conversation + new turns)
    S-->>H: AgentReply
    H-->>U: reply + tools_used + session_id
```

`/api/chat` is the same flow, but the gateway streams `StreamChunk`s
(text / tool / error) as Server-Sent Events instead of one reply.

The gateway does not get the whole stored history: the handoff window
is the last 2 exchanges (recency). Relevance selection by embedding —
the top 2 most relevant past exchanges plus the immediately preceding
one — is implemented in `src/agent_api/services/history_selection.py`
but on hold: it re-embeds every stored exchange on every turn, and
the vectors are not stored anywhere. It is a separate PR, enabled
with `HISTORY_SELECTION_MODE=relevance` once turn vectors are stored.
40 turns is only an absolute ceiling. The stored conversation is kept
whole — selection is a handoff window, not deletion.

History is per user, not per browser: `GET /api/sessions` lists the
authenticated caller's sessions (`{"sessions": [{"id",
"updated_at"}]}`, 401 unauthenticated; dev mode lists all), and the UI
fetches it after login and reconciles its localStorage copy against
the server list. Sessions bind to the first writer's principal; a
session owned by another user is a 403.

## How data capabilities are discovered and run

No per-entity tools are hardcoded. Capabilities live in
`registry/capabilities.yaml`; at runtime the agent finds the right one by
meaning, then runs it. The model supplies parameter **values** only — queries
and URLs are fixed in the registry.

```mermaid
sequenceDiagram
    participant M as Model
    participant D as discover_capability
    participant E as EmbeddingGateway
    participant R as CapabilityRepository
    participant X as execute_capability
    participant W as CapabilityExecutor
    participant DB as Snowflake / SQL Server / REST API

    Note over M: What tier is customer C-123?
    M->>D: discover_capability("customer tier lookup")
    D->>E: embed("customer tier lookup")
    E-->>D: vector
    D->>D: cosine similarity against<br/>pre-embedded capability descriptions
    D-->>M: id=customer_by_id + parameter schema
    M->>X: execute_capability("customer_by_id",<br/>{"customer_id": "C-123"})
    X->>R: get("customer_by_id")
    R-->>X: kind=snowflake, fixed parameterized query
    X->>X: validate params<br/>required · types · reject unknowns
    X->>W: execute(capability, params)
    W->>DB: run query with bound values
    DB-->>W: rows
    W-->>X: rows as JSON (max 50, truncated flag)
    X-->>M: JSON result
    Note over M: Customer C-123 is Gold tier.
```

If nothing matches, discovery says so instead of guessing. If parameters are
missing, mistyped, or unknown, execution returns a clean error — never a
traceback. The registry file is version-controlled: adding a capability is a
repo edit + review + deploy.

Description vectors are embedded once and cached in SQLite
(`EMBEDDING_CACHE_PATH`), so a restart doesn't re-embed thousands of
descriptions — only new or edited ones. To draft entries from a
Swagger/OpenAPI spec: `python -m agent_api.capability_import --from swagger
--spec openapi.json --connection <name> --out draft.yaml`. Output is a draft
for review; the `skills/capability-generator` skill documents the review
checklist (descriptions as user needs, example values, merge, test).

```yaml
# registry/capabilities.yaml — one entry exposes one dataset
- id: customer_by_id
  description: "Look up a customer's name, tier, and region by customer ID"
  kind: snowflake            # snowflake | sqlserver | http
  connection: snowflake_analytics   # key into DATA_CONNECTIONS (env JSON)
  mode: read                 # executors refuse anything else
  parameters:
    customer_id: {type: string, required: true}
  query: "SELECT name, tier, region FROM dim_customers WHERE customer_id = %(customer_id)s"
```

**Part 2 — Orientation / architecture.**

## Layers and dependency rules

```mermaid
flowchart TB
    CT["<b>controllers/</b> — inbound<br/>parse input, call the use case,<br/>map errors to HTTP status"]
    SV["<b>services/</b> — use cases<br/>AskAgentService depends on<br/>ports + domain only"]
    PT["<b>ports/</b> — contracts<br/>ModelGateway · ConversationRepository<br/>CapabilityRepository · CapabilityExecutor · EmbeddingGateway"]
    DM["<b>domain/</b> — pure logic<br/>conversation · capability ·<br/>prompt builder · cosine math"]
    TL["<b>tools/</b> — plugins<br/>one folder per tool;<br/>bare functions or create_tool(deps)"]
    AD["<b>adapters/</b> — implement ports<br/>gateways · repositories · executors<br/>all SDKs live here"]
    PL["<b>platform/</b> — shared technical capabilities<br/>retry with backoff + jitter"]
    MN(["<b>composition.py</b> — composition root<br/>ONLY place that reads config<br/>ONLY place that picks adapters"])

    CT --> SV --> PT
    TL --> PT
    SV --> DM
    AD -. implements .-> PT
    AD --> PL
    MN -. wires .-> CT
    MN -. wires .-> AD
    MN -. wires .-> TL
```

Rules: dependencies point one way (`controllers → services → ports`,
adapters implement ports). Tools never touch SDKs — data access goes through
a core-owned port. `config/settings.py` is the only place that reads the
environment.

## Switching framework and model

`composition.py` resolves the framework × provider matrix. The service only ever
sees a `ModelGateway`.

|                      | `ollama` (local)      | `gemini` (free tier)   | `bedrock` (AWS)        |
| -------------------- | --------------------- | ---------------------- | ---------------------- |
| `strands` (default)  | OllamaModelGateway    | GeminiModelGateway     | BedrockModelGateway    |
| `langgraph`          | LangGraphOllamaGateway| LangGraphGeminiGateway | not built (clear error)|

```bash
AGENT_FRAMEWORK=langgraph AGENT_MODEL_PROVIDER=gemini GEMINI_API_KEY=<key> python -m agent_api.main
```

Tools are defined once as Strands `@tool` functions; the LangGraph adapter
translates them to LangChain tools at the framework boundary. Embeddings stay
on the provider path either way.

The answering model can also vary per request: `ALLOWED_MODELS` maps
caller-facing keys to `{provider, model}` and the request's optional `model`
field selects one (ADR 0007). The framework does not vary per request.

## Resilience

- Transient failures (dropped connections, 429/5xx) retry with exponential
  backoff + jitter (`platform/retry.py`); bad input fails fast.
- `GET /api/health` is liveness; `GET /api/ready` is readiness (model
  reachable, store readable) for load balancers.
- Gateways are stateless per call; history durability comes from the store
  adapter (`memory` default, `sqlite` for restart-proof single host,
  Postgres built for multi-instance).

**Part 3 — Running it locally.**

## Run it

```bash
pip install -e ".[dev]"
python -m agent_api.main
curl -X POST localhost:8000/api/ask \
  -H 'Content-Type: application/json' \
  -d '{"message": "What is 6 * 7? Use the calculate tool.", "session_id": "demo"}'
```

## Run with Docker (local containers)

Three containers on one Docker network — API, UI, and an nginx front
door — with Okta login working end to end:

```bash
export AWS_PROFILE=<your SSO profile>
export AUTH_ISSUER=https://<tenant>.oktapreview.com/oauth2/<auth-server-id>
export AUTH_AUDIENCE=api://<your api audience>
export OIDC_CLIENT_ID=<the Okta SPA app's client id>

deploy/local/run.sh build
deploy/local/run.sh up      # UI at http://localhost:8501
deploy/local/run.sh down
```

Full settings, notes, and what the local run does and does not prove:
[`deploy/local/README.md`](deploy/local/README.md). For the other ways
to run locally — no containers, or Kubernetes (kind) — see
[`doc/run-locally.md`](doc/run-locally.md).

## Web UI

React chat frontend in `src/ui/` — ChatGPT-style layout, Claude-style warmth,
Gemini-style accents. Streams replies token-by-token over `/api/chat`.

```bash
cd src/ui && npm install && npm run dev    # http://localhost:5173
```

`/api/*` is proxied to the API in dev; the UI loads its OIDC/API
config at runtime from `/config.json`. See `src/ui/README.md`.

**Part 4 — Building on it.**

## Observability (OTLP tracing and metrics, ADR 0009)

Tracing is OpenTelemetry, Strands-native: framework spans
(`invoke_agent`, `chat`, `execute_tool`) nest under one `agent.turn`
span per turn, with `capability.resolve` / `capability.execute` spans
for the data-capability path and FastAPI/HTTPX auto-instrumentation
around them. LangGraph turns get the same per-step detail through the
OpenInference LangChain instrumentor (ADR 0010): a `LangGraph` root
span with chain, LLM, and tool spans beneath it, every content family
hidden by an explicit TraceConfig. Turn spans carry ids, counts, and lengths only — plus
the authenticated principal (`enduser.id`) and the resolved model
key/provider — never prompts, completions, row contents, parameter
values, or the bearer token. Content capture is forced OFF (Strands
emits content unredacted by default; setup overrides that
unconditionally — see the ADR).

Metrics ride the same endpoint decision: `agent.turn.count` /
`agent.turn.duration`, `capability.resolve.count` /
`capability.resolve.duration`, and `capability.execute.count` /
`capability.execute.duration`, plus an `agent.tokens` counter read off
the framework model spans' real usage attributes. Traces and metrics
are independent — either may be on while the other is off. No derived
cost is computed: no pricing is configured, and none is invented.

Configuration is the standard OTel environment; sampling is the SDK
default (100%) unless `OTEL_TRACES_SAMPLER` says otherwise:

| Variable | Meaning | Default |
| --- | --- | --- |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | Base OTLP/HTTP endpoint (`/v1/traces` and `/v1/metrics` appended) | _(unset: tracing and metrics are silent no-ops)_ |
| `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` | Full traces endpoint, used verbatim | _(unset)_ |
| `OTEL_EXPORTER_OTLP_METRICS_ENDPOINT` | Full metrics endpoint, used verbatim | _(unset)_ |
| `OTEL_EXPORTER_OTLP_HEADERS` / `OTEL_EXPORTER_OTLP_TRACES_HEADERS` | Export auth headers | _(unset)_ |
| `OTEL_SERVICE_NAME` | Service name in spans | `agent-api` |
| `OTEL_TRACES_SAMPLER` | Sampler, e.g. `parentbased_traceidratio` + `OTEL_TRACES_SAMPLER_ARG` | SDK default (100%) |

When no endpoint is configured, telemetry is a strict no-op: no
provider, no exporter, no network attempts, and startup never fails
over it. No backend is chosen in this repo — point the endpoint at
your collector (Langfuse Cloud and self-hosted Phoenix were the
review's candidates; the choice is still open). On Lambda the
exporter is synchronous per span and the handler force-flushes every
invocation, so spans survive freeze/thaw; elsewhere the standard
batch processor is used. `/api/health` and `/api/ready` are excluded
from tracing.

## Evals

The recorded eval set (`doc/evals.md`) is the fixed behavior check for
the Evaluate stage: golden cases that pin how the agent's capability
tools behave, run offline with `python -m agent_api.evals` — green or
red, in seconds, no model, no network. A behavior change (prompt, tool,
model, framework, threshold, trimming rule) runs this set before it
ships. Never edit a case to make it pass: fix the code.

**Part 5 — Deploying it.**

## Deploy on Kubernetes

Same manifests on EKS, GKE, AKS, or on-prem — see `deploy/k8s/README.md`.
Two Deployments (API + nginx-served UI), one Ingress (`/api/*` → API),
ConfigMap + Secret for env, and a Postgres StatefulSet for the
conversation store (swap for a managed database in prod). The API image is
built from the repo-root `Dockerfile`; the UI image from `src/ui/Dockerfile`.

On EKS the Terraform stack is app-only: the cluster, VPC/subnets, and
Postgres already exist outside the stack — it takes the existing
cluster's name (`EKS_CLUSTER_NAME`) and an existing Postgres DSN
(`TF_VAR_postgres_dsn`) as inputs and creates only the ECR repos, the
cluster's OIDC provider, and an IRSA role for the API pods
(`deploy/k8s/base/serviceaccount.yaml`, annotated by the deploy workflow
with the role ARN; the API Deployment runs as that ServiceAccount).
See `deploy/terraform/README.md` — including the state-migration
hazard if you are upgrading a stack that used to provision the
cluster itself.

## Run on AWS Lambda

The API also runs as a Lambda container image. The entrypoint is
`agent_api.controllers.lambda_handler.handler` (a Mangum adapter over the
same FastAPI app — no business-logic, tool, or provider changes). The UI
does not run on Lambda; serve it from S3 + CloudFront.

```bash
# Build the Lambda image (Dockerfile.lambda) and push it to ECR
docker build -f Dockerfile.lambda -t agent-api-lambda .
aws ecr get-login-password --region us-east-1 \
  | docker login --username AWS --password-stdin <account>.dkr.ecr.us-east-1.amazonaws.com
docker tag agent-api-lambda:latest <account>.dkr.ecr.us-east-1.amazonaws.com/agent-api-lambda:latest
docker push <account>.dkr.ecr.us-east-1.amazonaws.com/agent-api-lambda:latest

# Create the function with a Function URL. The Terraform stack defaults
# to AWS_IAM auth; NONE is allowed only behind CloudFront + WAF, now that
# the app enforces JWT auth itself (ADR 0008) — without that front door
# it stays dev-only. A browser UI cannot sign AWS_IAM requests, so with
# the default auth the CloudFront UI uses the JWT-authenticated path
# (NONE + CloudFront + WAF) to call the API from a browser.
# The deploy pipeline writes the UI's /config.json with apiUrl=<function_url>
# after apply, so the shipped UI points at the real API.
aws lambda create-function --function-name agent-api \
  --package-type Image \
  --code ImageUri=<account>.dkr.ecr.us-east-1.amazonaws.com/agent-api-lambda:latest \
  --role arn:aws:iam::<account>:role/agent-api-lambda-role \
  --timeout 900 --memory-size 1024
aws lambda create-function-url-config --function-name agent-api \
  --auth-type AWS_IAM --invoke-mode RESPONSE_STREAM
```

Required env vars on the function (the app is already env-driven, so no
code changes are needed for Lambda):

| Variable             | Value / note                                              |
| -------------------- | --------------------------------------------------------- |
| `CONVERSATION_STORE` | `postgres` — required. `memory` loses history every invocation; a sqlite file under `/tmp` is visible to only one execution environment. |
| `POSTGRES_DSN`       | Managed Postgres (e.g. RDS) the function can reach.       |
| `AGENT_MODEL_PROVIDER` | `gemini` or `bedrock` (Ollama is not reachable from Lambda). |
| `GEMINI_API_KEY`     | Required when provider is `gemini` (store in Secrets Manager or as an encrypted env var, never in the image). |
| `AWS_REGION`         | e.g. `us-east-1`; Bedrock credentials come from the Lambda execution role — no key in env. |
| `EMBEDDING_CACHE_PATH` | `/tmp/embedding_cache.db` — `/tmp` is the only writable directory. |
| `CAPABILITIES_PATH`  | `registry/capabilities.yaml` (already inside the image).  |

Streaming facts, stated plainly:

- **API Gateway cannot serve `/api/chat`.** Its integration timeout is
  29 seconds while an agent turn runs minutes, and it does not
  progressively stream responses. Serve chat through the Function URL
  (15-minute timeout) only. Health, ask, and ready fit either front door.
- **Chat on Lambda is buffered, not incrementally streamed.** Mangum
  buffers the whole ASGI response body, so `/api/chat` returns one
  complete SSE document (all `data:` lines, then `data: [DONE]`) instead
  of line-by-line. The body is still valid SSE and the UI parses it the
  same way; only incremental display is lost. True incremental
  streaming (Function URL in `RESPONSE_STREAM` mode plus a streaming
  runtime path) is a documented follow-up, not implemented here.
- **Embedding cache rebuilds on cold start.** The sqlite cache lives in
  `/tmp`, so a cold start re-embeds every capability description (at
  thousands of capabilities, thousands of embedding calls) before the
  first discovery. A shared cache (e.g. ElastiCache/Redis) is the
  follow-up; it is not built here.

## Pipelines

Deploys run from CI, never from a laptop: GitHub Actions
(`.github/workflows/deploy-lambda.yml` and `deploy-eks.yml`, plan →
review → apply, no bare `-auto-approve`) and a GitLab CI mirror
(`.gitlab-ci.yml`: tests with no AWS, build + push to ECR, deploy
placeholder disabled with `rules: when: never`).

Both pipelines use OIDC, never static AWS keys. Full setup — the OIDC
identity provider and role trust policies, the repo variables and
secrets, the deploy gates, and what the GitLab mirror needs before its
build stage can run — lives in
[`deploy/terraform/README.md`](deploy/terraform/README.md) (§ GitHub
Actions + OIDC and § GitLab CI). The GitLab pipeline has not run on a
real GitLab runner yet; its `sub`-claim format is GitLab's documented
default, unconfirmed against a real minted token.

**Part 6 — Reference.**

## Configure

| Variable               | Default                  | Purpose                                              |
| ---------------------- | ------------------------ | ---------------------------------------------------- |
| AGENT_FRAMEWORK        | `strands`                | `strands` or `langgraph` (ADR 0003)                  |
| AGENT_MODEL_PROVIDER   | `ollama`                 | `ollama` (local, free), `gemini`, or `bedrock`      |
| OLLAMA_HOST            | `http://localhost:11434` | Ollama server address                                |
| OLLAMA_MODEL           | `qwen2.5:1.5b`           | Chat model for `ollama`                              |
| GEMINI_MODEL           | `gemini-flash-latest`    | Chat model for `gemini`                              |
| GEMINI_API_KEY         | —                        | Required when provider is `gemini`                   |
| OLLAMA_EMBED_MODEL     | `nomic-embed-text`       | Embedding model for capability discovery             |
| GEMINI_EMBED_MODEL     | `gemini-embedding-001`   | Embedding model when provider is `gemini`            |
| AWS_REGION             | `us-east-1`              | AWS region for `bedrock` (or `AWS_REGION` env)       |
| BEDROCK_MODEL_ID       | `us.anthropic.claude-sonnet-5-5` | Chat model for `bedrock` (cross-region profile) |
| BEDROCK_EMBED_MODEL    | `amazon.titan-embed-text-v2:0` | Embedding model when provider is `bedrock`    |
| ALLOWED_MODELS         | — (just the configured model) | JSON: per-request model allowlist, key → `{provider, model}` (ADR 0007) |
| AUTH_ISSUER            | — (fail-closed)          | OIDC issuer URL; enables JWT auth (ADR 0008)            |
| AUTH_AUDIENCE          | —                        | Expected JWT audience; required when `AUTH_ISSUER` is set |
| AUTH_JWKS_URL          | — (via discovery)        | JWKS URL override; default derives from the issuer      |
| AUTH_DISABLED          | —                        | `true` = dev-only opt-out: no auth, fail-closed off     |
| RETRY_MAX_ATTEMPTS     | `3`                      | Retry attempts for transient failures                |
| RETRY_BASE_DELAY       | `0.5`                    | Base backoff delay in seconds (jittered)             |
| CONVERSATION_STORE     | `memory`                 | `memory` (process-local), `sqlite`, or `postgres`        |
| SQLITE_PATH            | `conversations.db`       | SQLite file when store is `sqlite`                   |
| POSTGRES_DSN           | —                        | e.g. `postgres://user:pass@host:5432/db` (store `postgres`) |
| EMBEDDING_CACHE_PATH   | `embedding_cache.db`     | SQLite file caching description vectors              |
| CAPABILITIES_PATH      | `registry/capabilities.yaml` | Data capability registry                         |
| DATA_CONNECTIONS       | `{}`                     | JSON: named data-source connections (see below)      |
| PORT                   | `8000`                   | API port                                             |

`ALLOWED_MODELS` lets callers pick the answering model per request by key
(ADR 0007): the request's optional `model` field names a key, `"default"`
(or absent) means the configured provider + model, and unknown keys are a
400. Only server-configured keys exist — callers can never supply a
provider/model pair directly. The framework stays as configured and
embeddings stay on the provider path; only the chat model switches. A key
whose provider is incompatible with the configured framework (langgraph ×
bedrock) fails startup. Example (keys are opaque names, not secrets):

```json
{"sonnet": {"provider": "bedrock", "model": "us.anthropic.claude-sonnet-5-5"},
 "flash": {"provider": "gemini", "model": "gemini-flash-latest"}}
```

`DATA_CONNECTIONS` maps connection names (as referenced by the registry) to
configs — secrets live here, never in the YAML:

```json
{"snowflake_analytics": {"account": "...", "user": "...", "private_key": "...",
 "warehouse": "...", "database": "..."},
 "orders_api": {"base_url": "https://api.example.com", "api_key": "..."}}
```

## API

| Method | Path         | Description                                                        |
| ------ | ------------ | ------------------------------------------------------------------ |
| GET    | /api/health  | `{"status": "ok", "model": ..., "models": [...], "default_model": "default"}` (liveness) |
| GET    | /api/ready   | `{"status": "ready"}` or 503 `{"status": "not_ready", ...}`         |
| POST   | /api/ask     | `{message, session_id, model?}` → `{reply, tools_used, session_id}` — `model` is an `ALLOWED_MODELS` key (ADR 0007); absent means the configured model. Requires `Authorization: Bearer <token>` when auth is on (ADR 0008) |
| POST   | /api/chat    | Streams the reply as Server-Sent Events (text/tool/error chunks); same optional `model` field as `/api/ask`; same bearer requirement, validated before the stream starts |
| GET    | /api/sessions | `{"sessions": [{"id", "updated_at"}]}` — the authenticated caller's sessions only (401 unauthenticated; dev mode lists all). The UI fetches it after login and reconciles its localStorage copy |
| DELETE | /api/sessions/{session_id} | Clears a session's history (fresh start for a bricked session); a session owned by another user is a 403 |

Errors: invalid input (including an unknown `model` key) → 400; missing/invalid/expired token → 401; a session owned by another user → 403; auth infrastructure unreachable → 503; model/data failure → 502 with a clean message.

Authentication (ADR 0008): when `AUTH_ISSUER` is configured, every data endpoint requires a bearer token (OIDC JWT — Okta first, generic OIDC path); `/api/health` and `/api/ready` stay public. Sessions bind to the first writer's principal. The UI forces login (Authorization Code + PKCE) and sends the token on every call; a capability with `forward_user_token: true` forwards it to the downstream API. With `AUTH_DISABLED=true` (local dev only) the API runs open, exactly as before.

## Project map

```text
src/agent_api/
  composition.py          composition root: reads config, wires everything
  main.py                 thin CLI entrypoint over composition.build_app()
  config/settings.py      load/parse/validate settings (env vars)
  controllers/http.py     inbound HTTP adapter: routes, validation, error mapping
  services/ask_agent.py   the "ask the agent" use case (depends only on ports)
  domain/                 technology-independent core: conversation, capability,
                          prompt builder, cosine similarity
  tools/                  one folder per tool plugin (auto-discovered, see ADR 0001)
                          factory plugins expose create_tool(deps) for injection
  ports/                  outbound contracts: model_gateway, conversation_repository,
                          capability_repository, capability_executor,
                          embedding_gateway, embedding_cache
  adapters/               port implementations: strands/langgraph gateways (× ollama/gemini),
                          memory/sqlite repos, yaml registry, http/snowflake/sqlserver
                          executors, ollama/gemini embeddings, sqlite embedding cache
  capability_import/      spec → draft capability YAML (swagger now, snowflake planned)
  platform/               shared technical capabilities: retry with backoff
registry/capabilities.yaml
src/ui/                      React chat frontend (see src/ui/README.md)
skills/capability-generator/ project skill: generate → review → merge → test
doc/
  hexagonal-architecture.md
  platform-principles.md  cloud-agnostic, resilient, multi-runtime, model-agnostic
  data-capabilities.md    registry-driven org data access (Snowflake/SQL Server/HTTP)
  adr/                    architecture decision records
```

## Docs

Full index: [`doc/README.md`](doc/README.md). Every document carries its
own `Contents` section at the top. In book order:

| Doc | What it is |
| --- | ---------- |
| `doc/hexagonal-architecture.md` | Part 2 — Structure rules: layers, ports, dependency directions (from the original Drive doc) |
| `doc/platform-principles.md` | Part 2 — Platform qualities: cloud-agnostic, resilient, multi-runtime, model-agnostic + conformance checklist |
| `doc/architecture-reference.md` | Part 2 — Checklist distilled from building this platform, for the next project |
| `doc/run-locally.md` | Part 3 — Run it locally, three ways: no containers, containers, Kubernetes (kind) |
| `doc/data-capabilities.md` | Part 4 — Registry format, discovery/execution flow, guardrails, access model |
| `doc/evals.md` | Part 4 — Recorded eval set: golden capability-behavior cases, run offline with `python -m agent_api.evals` |
| `doc/developer-guide.md` | Part 4 — Contributor handbook: layout, conventions, operations, sandbox quirks |
| `deploy/k8s/README.md` | Part 5 — Kubernetes manifests: any cloud, selective apply, TLS warning |
| `doc/deployment-strategies.md` | Part 5 — Deployment strategies and working standards: which platform to run on, what each stack creates vs expects, front doors, images, config/secrets, control-plane resources — plus the standards that prevent rework, and how they are reviewed and refined |
| `deploy/terraform/README.md` | Part 5 — Terraform stacks (Lambda + app-only EKS), state backend, pipelines/OIDC, GitLab CI, first deployment, known follow-ups |
| `doc/agent-lifecycle.md` | Part 6 — ADLC: stages, gates, and the ship checklist |
| `doc/guardrails.md` | Part 6 — Guardrail catalog — enforced vs. planned, honestly marked |
| `doc/approvals.md` | Part 6 — Approval matrix, what counts as approval, emergency path |
| `doc/adr/` | Part 6 — Decision records: 0001 tools folder · 0002 capability registry · 0003 dual frameworks · 0004 no composites · 0005 proxy strip · 0006 shared executor base · 0007 dynamic model selection · 0008 authentication · 0009 OTLP observability · 0010 LangGraph OTel detail |

## Principles in one line each

- **Hexagonal**: core knows nothing outbound; adapters implement ports; `composition.py` wires everything.
- **Model-agnostic**: every model call goes through `ModelGateway`; provider switch is one env var.
- **Framework-agnostic**: Strands and LangGraph both implement `ModelGateway`; tools are defined once.
- **Data by configuration**: new dataset = one YAML entry + one named connection. No code.
- **Least privilege**: read-only executors, minimal columns, 50-row caps, service credentials scoped down.
- **Reviewed, not runtime**: the registry is code — edits need repo access and review.
