#!/usr/bin/env bash
# Local three-container stack: API + UI + nginx front door.
#
# Reconstructed 2026-11-25 from Rahul's working run (2026-11-24) on his
# laptop — see deploy/local/README.md. His values (Okta tenant, AWS SSO
# profile, registry file) are NOT in here: everything deployment-specific
# comes from settings, listed in the README. Nothing in this script is a
# secret; the secrets arrive at runtime from your SSO profile and your
# Okta app.
#
# Settings live in deploy/local/.env when present (copy .env.example and
# fill it in), otherwise in the environment. A value in .env overrides
# an exported one when both set it — keep one source of truth: the file.
#
# Usage, from the repo root:
#   deploy/local/run.sh build   # base images + API image + UI image
#   deploy/local/run.sh up      # network + 3 containers (fresh AWS creds)
#   deploy/local/run.sh down    # remove the containers
#   deploy/local/run.sh status  # show which containers are running
#
# Requires: docker, bash. `up` also needs the aws CLI v2 with an SSO
# profile when the model provider is bedrock (the default).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="${REPO_DIR:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

if [[ -f "$SCRIPT_DIR/.env" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "$SCRIPT_DIR/.env"
    set +a
fi

NETWORK="${NETWORK:-agent-net}"
API_IMAGE="${API_IMAGE:-agent-api:local}"
UI_IMAGE="${UI_IMAGE:-agent-ui:local}"
API_PORT="${API_PORT:-8000}"
FRONT_DOOR_PORT="${FRONT_DOOR_PORT:-8501}"
FRONT_DOOR_CONF="${FRONT_DOOR_CONF:-$SCRIPT_DIR/front-door.conf}"

# Model + region. Bedrock is the default: the API container has no AWS
# keys of its own — it gets short-lived SSO credentials at `up` time.
AWS_REGION="${AWS_REGION:-us-east-1}"
AGENT_MODEL_PROVIDER="${AGENT_MODEL_PROVIDER:-bedrock}"

CAPABILITIES_PATH="${CAPABILITIES_PATH:-registry/capabilities.yaml}"
# DATA_CONNECTIONS: either a file (DATA_CONNECTIONS_FILE) whose contents
# become the env var, or the env var itself. The JSON holds service
# credentials — never commit the file.
DATA_CONNECTIONS_ARG=()
if [[ -n "${DATA_CONNECTIONS_FILE:-}" ]]; then
    DATA_CONNECTIONS_ARG=(-e "DATA_CONNECTIONS=$(cat "$DATA_CONNECTIONS_FILE")")
elif [[ -n "${DATA_CONNECTIONS:-}" ]]; then
    DATA_CONNECTIONS_ARG=(-e "DATA_CONNECTIONS=$DATA_CONNECTIONS")
fi

# Auth, resolved only when `up` runs — `build`, `down`, and `status`
# need no settings at all. Two ways to run: with sign-in (Okta, the
# default) or without it (AUTH_DISABLED=true, local testing only, never
# for a shared deployment). The API itself is fail-closed — it refuses
# to start with no issuer and no explicit opt-out — so the opt-out must
# reach the API container too, not just the UI.
AUTH_ENV=()
UI_ENV=()
resolve_auth() {
    if [[ "${AUTH_DISABLED:-false}" == "true" ]]; then
        AUTH_ENV=(-e "AUTH_DISABLED=true")
        UI_ENV=(-e "AUTH_DISABLED=true")
        return
    fi
    : "${AUTH_ISSUER:?set AUTH_ISSUER in deploy/local/.env or the environment (e.g. https://<tenant>.oktapreview.com/oauth2/<auth-server-id>)}"
    : "${AUTH_AUDIENCE:?set AUTH_AUDIENCE in deploy/local/.env or the environment (e.g. api://sandbox.example.com)}"
    : "${OIDC_CLIENT_ID:?set OIDC_CLIENT_ID in deploy/local/.env or the environment (the Okta SPA app client id)}"
    AUTH_ENV=(
        -e "AUTH_ISSUER=$AUTH_ISSUER"
        -e "AUTH_AUDIENCE=$AUTH_AUDIENCE"
    )
    # The UI reads the same values at runtime from config.json, rendered
    # by the entrypoint from the UI container's env — nothing is baked
    # into the image anymore. apiUrl stays empty here: the UI calls
    # relative /api/* through the front door.
    # No OIDC_AUDIENCE: the UI checks it against the ID token's `aud`,
    # which Okta sets to the client id. Passing the API audience here made
    # every sign-in fail with "the identity token was issued for a
    # different audience"; left out, the UI uses the client id.
    UI_ENV=(
        -e "OIDC_ISSUER=$AUTH_ISSUER"
        -e "OIDC_CLIENT_ID=$OIDC_CLIENT_ID"
    )
}

# Plain-English preflights: Docker's own errors ("Cannot connect to the
# Docker daemon", "Unable to find image") say nothing a first-timer can
# act on, so check first and say what to do.
need_docker() {
    if ! command -v docker >/dev/null 2>&1; then
        echo "Docker is not installed. Install Docker Desktop (https://www.docker.com/products/docker-desktop/) and try again." >&2
        exit 1
    fi
    if ! docker info >/dev/null 2>&1; then
        echo "Docker is installed but not running. Start Docker Desktop and try again." >&2
        exit 1
    fi
}

# Base images come from ECR Public directly in the Dockerfiles
# (Docker Hub 429s on rate-limited networks), so there is no
# pull-and-retag step here anymore.
build_api() {
    # The repo's Dockerfile as is: copies src/ and registry/, including
    # the capability files. Changing capabilities means rebuilding, or
    # mounting a file and pointing CAPABILITIES_PATH at it (see README).
    docker build -t "$API_IMAGE" "$REPO_DIR"
}

build_ui() {
    # The UI image carries no settings: it loads them at runtime from
    # /config.json, rendered at container start (see cmd_up). Build
    # once, run anywhere — no build args.
    docker build -t "$UI_IMAGE" -f "$REPO_DIR/src/ui/Dockerfile" "$REPO_DIR"
}

cmd_build() {
    need_docker
    build_api
    build_ui
}

cmd_up() {
    need_docker
    resolve_auth

    # Idempotent: a previous `up` (or a half-failed one) leaves containers
    # behind, and `docker run --name` refuses a taken name. Remove them
    # first so re-running `up` — e.g. for fresh AWS creds — just works.
    docker rm -f agent-api agent-ui agent-door 2>/dev/null || true
    docker network create "$NETWORK" 2>/dev/null || true

    # AWS credentials, bedrock only: an Ollama or Gemini run needs no AWS
    # at all. The keys are short-lived, so if Bedrock calls start failing,
    # run `up` again for fresh ones. A deployed container would use an
    # IAM role instead (see README).
    AWS_ENV=()
    if [[ "$AGENT_MODEL_PROVIDER" == "bedrock" ]]; then
        : "${AWS_PROFILE:?set AWS_PROFILE in deploy/local/.env or the environment (an SSO profile; its credentials are exported fresh on every up)}"
        if ! command -v aws >/dev/null 2>&1; then
            echo "The aws CLI is not installed. Install AWS CLI v2 (https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) and try again." >&2
            exit 1
        fi
        if ! aws sts get-caller-identity --profile "$AWS_PROFILE" >/dev/null 2>&1; then
            echo "AWS sign-in has expired, or the profile '$AWS_PROFILE' does not exist. Run: aws sso login --profile $AWS_PROFILE" >&2
            exit 1
        fi
        # Load the short-lived keys into this script's environment and pass
        # them to Docker by name (-e NAME with no value — take it from the
        # environment). No temp file, and the values never appear on a
        # command line. (A process substitution stored in an array does
        # not work: bash closes /dev/fd/NN as soon as the assignment ends,
        # so the later docker run failed with "--env-file: open
        # /dev/fd/63: no such file or directory".)
        eval "$(aws configure export-credentials --profile "$AWS_PROFILE" --format env)"
        AWS_ENV=(-e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN)
    fi

    # Images must exist — `up` before `build` fails with a confusing
    # "Unable to find image" from Docker.
    for img in "$API_IMAGE" "$UI_IMAGE"; do
        if ! docker image inspect "$img" >/dev/null 2>&1; then
            echo "Image $img is not built yet. Run: deploy/local/run.sh build" >&2
            exit 1
        fi
    done

    # API: settings go in as environment variables.
    docker run -d --name agent-api --network "$NETWORK" -p "$API_PORT:8000" \
        "${AWS_ENV[@]}" \
        -e "AWS_REGION=$AWS_REGION" \
        -e "AGENT_MODEL_PROVIDER=$AGENT_MODEL_PROVIDER" \
        "${AUTH_ENV[@]}" \
        -e "CAPABILITIES_PATH=$CAPABILITIES_PATH" \
        "${DATA_CONNECTIONS_ARG[@]}" \
        "$API_IMAGE"

    # UI: nginx serving the production build on port 8080, reachable
    # only on the Docker network — the front door is the only way in.
    docker run -d --name agent-ui --network "$NETWORK" "${UI_ENV[@]}" "$UI_IMAGE"

    # Front door: nginx on host port 8501, the address registered in
    # Okta. Sends /api/* to the API container and everything else to
    # the UI container (see front-door.conf).
    docker run -d --name agent-door --network "$NETWORK" -p "$FRONT_DOOR_PORT:8080" \
        -v "$FRONT_DOOR_CONF:/etc/nginx/conf.d/default.conf:ro" \
        public.ecr.aws/nginx/nginx-unprivileged:1.28-alpine

    echo "UI: http://localhost:$FRONT_DOOR_PORT"
    echo "API (via the front door): http://localhost:$FRONT_DOOR_PORT/api/health"
}

cmd_down() {
    if ! command -v docker >/dev/null 2>&1; then
        echo "Docker is not installed; nothing to stop."
        return
    fi
    docker rm -f agent-api agent-ui agent-door 2>/dev/null || true
    docker network rm "$NETWORK" 2>/dev/null || true
}

cmd_status() {
    need_docker
    docker ps --filter "name=agent-api" --filter "name=agent-ui" --filter "name=agent-door" \
        --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
    echo "UI: http://localhost:$FRONT_DOOR_PORT"
}

case "${1:-}" in
    build) cmd_build ;;
    up)    cmd_up ;;
    down)  cmd_down ;;
    status) cmd_status ;;
    *)
        echo "usage: $0 {build|up|down|status}" >&2
        echo "  build   # API image + UI image (bases from ECR Public)" >&2
        echo "  up      # network + 3 containers (fresh AWS credentials each time)" >&2
        echo "  down    # remove the containers" >&2
        echo "  status  # show which containers are running" >&2
        exit 2
        ;;
esac
