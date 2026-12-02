# Agent Data Platform

An agent platform: one HTTP API that invokes an AI agent, a React chat UI,
and a registry that connects the agent to organization data (Snowflake,
SQL Server, REST APIs) discovered at runtime. Switch the agent framework
(Strands / LangGraph) and the model (Ollama / Gemini) with env vars — the
service never knows which is running. The agent answers questions with tools,
including organization data discovered by meaning from the capability registry.

Read it like a book: the index is [`doc/README.md`](doc/README.md).
Every chapter carries its own `Contents` section at the top.

## Quick start

```bash
pip install -e ".[dev]"
python -m agent_api.main
curl -X POST localhost:8000/api/ask \
  -H 'Content-Type: application/json' \
  -d '{"message": "What is 6 * 7? Use the calculate tool.", "session_id": "demo"}'
```

No containers needed for this. For the other three ways to run
(container, Kubernetes, Lambda), see
[`doc/guidelines/deployment-strategies.md`](doc/guidelines/deployment-strategies.md).

## Chapters

| Part | What it covers | Start here |
| --- | --- | --- |
| 1 — What the system is | Overview, how a question is answered, capability discovery, project map | [`doc/overview.md`](doc/overview.md) |
| 2 — Orientation / architecture | Layers, framework/model switching, resilience, structure rules | [`doc/guidelines/hexagonal-architecture.md`](doc/guidelines/hexagonal-architecture.md) |
| 3 — Running it locally | No containers, containers, Kubernetes (kind), Lambda | [`doc/guidelines/deployment-strategies.md`](doc/guidelines/deployment-strategies.md) |
| 4 — Building on it | Capabilities, generator skill, evals, developer guide, observability | [`doc/data-capabilities.md`](doc/data-capabilities.md) |
| 5 — Deploying it | Deployment strategies, k8s manifests, Terraform stacks, Lambda | [`doc/guidelines/deployment-strategies.md`](doc/guidelines/deployment-strategies.md) |
| 6 — Reference | Lifecycle, guardrails, approvals, configuration, API, ADRs | [`doc/configuration.md`](doc/configuration.md) |

Working rules for agents: [`AGENTS.md`](AGENTS.md). Living list of
follow-ups: [`TODO.md`](TODO.md).
