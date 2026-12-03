#!/usr/bin/env bash
# Local kind cluster: the same stack as deploy/local/run.sh, on a
# local Kubernetes cluster instead of plain containers, reached at
# http://localhost through the Ingress.
#
# Everything deployment-specific comes from settings, listed in
# deploy/local/README.md ("Run it on a local Kubernetes cluster
# (kind)"). Nothing in this script is a secret; the secrets arrive at
# runtime from your SSO profile and your Okta app.
#
# Settings live in deploy/local/.env when present (copy .env.example
# and fill it in), otherwise in the environment. A value in .env
# overrides an exported one when both set it — keep one source of
# truth: the file.
#
# Usage, from the repo root:
#   deploy/local/kind.sh up      # cluster + ingress + images + Secret + manifests
#   deploy/local/kind.sh down    # delete the cluster
#   deploy/local/kind.sh status  # show cluster + pods
#
# Requires: docker, kind, kubectl, bash. `up` also needs the aws CLI
# v2 with an SSO profile when the model provider is bedrock (the
# default).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="${REPO_DIR:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

if [[ -f "$SCRIPT_DIR/.env" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "$SCRIPT_DIR/.env"
    set +a
fi

CLUSTER_NAME="${CLUSTER_NAME:-agent-platform}"
KIND_CONFIG="${KIND_CONFIG:-$SCRIPT_DIR/kind-config.yaml}"
INGRESS_URL="https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml"
API_IMAGE="agent-data-platform:latest"
UI_IMAGE="agent-ui:latest"

# Model + region. Bedrock is the default: the API pods get short-lived
# SSO credentials in the Secret at `up` time (kind has no IRSA).
AWS_REGION="${AWS_REGION:-us-east-1}"
AGENT_MODEL_PROVIDER="${AGENT_MODEL_PROVIDER:-bedrock}"

# DATA_CONNECTIONS: either a file (DATA_CONNECTIONS_FILE) whose
# contents become the value, or the env var itself. The JSON holds
# service credentials — never commit the file.
DATA_CONNECTIONS_VALUE="${DATA_CONNECTIONS:-{}}"
if [[ -n "${DATA_CONNECTIONS_FILE:-}" ]]; then
    DATA_CONNECTIONS_VALUE="$(cat "$DATA_CONNECTIONS_FILE")"
fi

# Auth, resolved only when `up` runs — `down` and `status` need no
# settings at all. Same two ways as run.sh: with sign-in (Okta, the
# default) or without it (AUTH_DISABLED=true, local testing only,
# never for a shared deployment). The API itself is fail-closed — it
# refuses to start with no issuer and no explicit opt-out.
resolve_auth() {
    if [[ "${AUTH_DISABLED:-false}" == "true" ]]; then
        return
    fi
    : "${AUTH_ISSUER:?set AUTH_ISSUER in deploy/local/.env or the environment (e.g. https://<tenant>.oktapreview.com/oauth2/<auth-server-id>)}"
    : "${AUTH_AUDIENCE:?set AUTH_AUDIENCE in deploy/local/.env or the environment (e.g. api://sandbox.example.com)}"
    : "${OIDC_CLIENT_ID:?set OIDC_CLIENT_ID in deploy/local/.env or the environment (the Okta SPA app client id)}"
}

# Plain-English preflights: the tools' own errors ("Cannot connect to
# the Docker daemon", "kind: command not found") say nothing a
# first-timer can act on, so check first and say what to do.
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

need_kind() {
    if ! command -v kind >/dev/null 2>&1; then
        echo "kind is not installed. Install it (https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and try again." >&2
        exit 1
    fi
}

need_kubectl() {
    if ! command -v kubectl >/dev/null 2>&1; then
        echo "kubectl is not installed. Install it (https://kubernetes.io/docs/tasks/tools/) and try again." >&2
        exit 1
    fi
}

cluster_exists() {
    kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"
}

cmd_up() {
    need_docker
    need_kind
    need_kubectl
    resolve_auth

    # AWS credentials, bedrock only: an Ollama or Gemini run needs no
    # AWS at all. The keys are short-lived, so if Bedrock calls start
    # failing, run `up` again for fresh ones. A deployed cluster would
    # use an IRSA role instead.
    AWS_ARGS=()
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
        # Load the short-lived keys into this script's environment (a
        # process substitution stored in a variable dies with the
        # assignment — bash closes /dev/fd/NN — so never put <(...) in
        # an array; see run.sh). The values never appear on a command
        # line: they reach the Secret from the environment below.
        eval "$(aws configure export-credentials --profile "$AWS_PROFILE" --format env)"
        AWS_ARGS=(
            --from-literal=AWS_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID"
            --from-literal=AWS_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY"
            --from-literal=AWS_SESSION_TOKEN="$AWS_SESSION_TOKEN"
        )
    elif [[ "$AGENT_MODEL_PROVIDER" == "ollama" ]]; then
        echo "Note: no Ollama server runs in this cluster — the API pods will stay not-ready unless OLLAMA_HOST points at one." >&2
    fi

    # 1. Cluster (idempotent: reuse it if it already exists).
    if cluster_exists; then
        echo "Cluster '$CLUSTER_NAME' already exists — reusing it."
    else
        echo "Creating cluster '$CLUSTER_NAME'..."
        if ! kind create cluster --name "$CLUSTER_NAME" --config "$KIND_CONFIG" 2>&1; then
            echo "kind could not create the cluster. If it mentions port 80, something else is already using it (stop it, or change hostPort in deploy/local/kind-config.yaml — and the Okta redirect URI must then include that port). On Linux, binding host port 80 needs privileges; on macOS/Windows Docker Desktop it works as-is." >&2
            exit 1
        fi
    fi

    # 2. Ingress controller (re-applying an installed one is harmless).
    echo "Installing the ingress controller..."
    kubectl apply -f "$INGRESS_URL"
    kubectl -n ingress-nginx wait --for=condition=ready pod \
        --selector=app.kubernetes.io/component=controller --timeout=180s

    # 3. Images, tagged exactly as the manifests expect, then loaded
    # into the cluster. Rebuilt on every `up` (Docker's layer cache
    # makes this fast after the first build) so the cluster never runs
    # a stale image. run.sh build needs no settings.
    echo "Building images..."
    API_IMAGE="$API_IMAGE" UI_IMAGE="$UI_IMAGE" "$SCRIPT_DIR/run.sh" build
    kind load docker-image "$API_IMAGE" "$UI_IMAGE" --name "$CLUSTER_NAME"

    # 4. Namespace first: the Secret needs it to exist.
    kubectl apply -f "$REPO_DIR/deploy/k8s/base/namespace.yaml"

    # 5. Secret, from .env (never committed). The apply-through-dry-run
    # form makes re-running `up` update it in place. In-cluster
    # Postgres user/password are both `agent` (dev only, never prod).
    # GEMINI_API_KEY is a required key in the API Deployment, so it is
    # always set here — empty when the provider is not gemini.
    kubectl -n agent-platform create secret generic agent-platform-secrets \
        --from-literal=POSTGRES_DSN='postgres://agent:agent@postgres:5432/agentdb' \
        --from-literal=DATA_CONNECTIONS="$DATA_CONNECTIONS_VALUE" \
        --from-literal=GEMINI_API_KEY="${GEMINI_API_KEY:-}" \
        "${AWS_ARGS[@]}" \
        --dry-run=client -o yaml | kubectl apply -f -

    # 6. Manifests: substitute the tenant values into a temporary copy
    # of the tree (never the committed files — the committed ConfigMap
    # keeps its placeholders), then apply the kind-localhost overlay
    # (base + sandbox Postgres, Ingress host `localhost`).
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    cp -r "$REPO_DIR/deploy/k8s" "$TMP_DIR/k8s"
    CONFIGMAP="$TMP_DIR/k8s/base/configmap.yaml"
    if [[ "${AUTH_DISABLED:-false}" == "true" ]]; then
        # No issuer, no audience: replace the issuer line with the
        # opt-out and drop the audience line (an empty issuer +
        # AUTH_DISABLED=true is what settings.py accepts). OIDC_CLIENT_ID
        # stays empty — the UI reads AUTH_DISABLED for its no-auth mode.
        sed -i -e 's|^  AUTH_ISSUER: .*|  AUTH_DISABLED: "true"|' \
               -e '/^  AUTH_AUDIENCE:/d' "$CONFIGMAP"
    else
        sed -i -e "s|^  AUTH_ISSUER: .*|  AUTH_ISSUER: \"$AUTH_ISSUER\"|" \
               -e "s|^  AUTH_AUDIENCE: .*|  AUTH_AUDIENCE: \"$AUTH_AUDIENCE\"|" \
               -e "s|^  OIDC_CLIENT_ID: .*|  OIDC_CLIENT_ID: \"$OIDC_CLIENT_ID\"|" \
               "$CONFIGMAP"
    fi
    sed -i "s|^  AGENT_MODEL_PROVIDER: .*|  AGENT_MODEL_PROVIDER: \"$AGENT_MODEL_PROVIDER\"|" "$CONFIGMAP"
    kubectl apply -k "$TMP_DIR/k8s/overlays/kind-localhost"

    # 7. Restart so a re-run of `up` actually takes effect: a Secret
    # or image change alone does not restart the pods (and the
    # manifests use IfNotPresent with fixed tags). Same semantic as
    # run.sh up, which recreates the containers every time.
    kubectl -n agent-platform rollout restart deployment/agent-api deployment/agent-ui

    # 8. Wait for the pods, then say where it is.
    kubectl -n agent-platform rollout status statefulset/postgres --timeout=5m
    kubectl -n agent-platform rollout status deployment/agent-api --timeout=10m
    kubectl -n agent-platform rollout status deployment/agent-ui --timeout=10m

    echo "Ready: open http://localhost"
    echo "API health: http://localhost/api/health"
}

cmd_down() {
    if ! command -v kind >/dev/null 2>&1; then
        echo "kind is not installed; nothing to stop."
        return
    fi
    if ! cluster_exists; then
        echo "No kind cluster named '$CLUSTER_NAME' — nothing to stop."
        return
    fi
    kind delete cluster --name "$CLUSTER_NAME"
    echo "Cluster '$CLUSTER_NAME' deleted (including its Postgres data and loaded images)."
}

cmd_status() {
    need_docker
    need_kind
    need_kubectl
    if ! cluster_exists; then
        echo "No kind cluster named '$CLUSTER_NAME' is running."
        echo "Start it with: deploy/local/kind.sh up"
        return
    fi
    if ! kubectl -n agent-platform get pods 2>/dev/null; then
        echo "Cluster '$CLUSTER_NAME' is up but nothing is applied yet."
        echo "Apply the manifests with: deploy/local/kind.sh up"
        return
    fi
    echo "Open http://localhost (sign in with Okta, or straight to chat with AUTH_DISABLED=true)."
}

case "${1:-}" in
    up)     cmd_up ;;
    down)   cmd_down ;;
    status) cmd_status ;;
    *)
        echo "usage: $0 {up|down|status}" >&2
        echo "  up      # cluster + ingress + images + Secret + manifests (re-run for fresh AWS credentials)" >&2
        echo "  down    # delete the cluster" >&2
        echo "  status  # show cluster + pods" >&2
        exit 2
        ;;
esac
