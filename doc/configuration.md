# Configuration

Environment variables for the API. Part 6 of the book; the full index is [README.md](README.md).

## Contents

- [Environment variables](#environment-variables)
- [Per-request model (`ALLOWED_MODELS`)](#per-request-model-allowed_models)
- [Data connections (`DATA_CONNECTIONS`)](#data-connections-data_connections)

## Environment variables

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

## Per-request model (`ALLOWED_MODELS`)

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

## Data connections (`DATA_CONNECTIONS`)

`DATA_CONNECTIONS` maps connection names (as referenced by the registry) to
configs — secrets live here, never in the YAML:

```json
{"snowflake_analytics": {"account": "...", "user": "...", "private_key": "...",
 "warehouse": "...", "database": "..."},
 "orders_api": {"base_url": "https://api.example.com", "api_key": "..."}}
```
