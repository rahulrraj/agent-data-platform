# Run the stack locally

Two ways to run the same stack on your own machine, from the same
settings file (`deploy/local/.env`): in containers, or on a local
Kubernetes cluster (kind). The generic template for these ways is
[`doc/guidelines/deployment-strategies.md`](../../doc/guidelines/deployment-strategies.md)
§2 (containers) and §3 (Kubernetes).

## Contents

- [Run it in containers](#run-it-in-containers)
- [Run it on a local Kubernetes cluster (kind)](#run-it-on-a-local-kubernetes-cluster-kind)

## Run it in containers

### What you need

- Docker Desktop, running.
- A terminal with `bash`, run from the repo root.
- An Okta SPA app with `http://localhost:8501` as a sign-in redirect
  URI and Trusted Origin — or set `AUTH_DISABLED=true` in `.env` to
  skip sign-in.
- For Bedrock (the default model): AWS CLI v2 and an SSO profile with
  Bedrock access. Ollama or Gemini need no AWS.

### First run

1. `cp deploy/local/.env.example deploy/local/.env` and fill in the
   four values (the file says which).
2. `deploy/local/run.sh build` (first run only, a few minutes).
3. `deploy/local/run.sh up`
4. Open <http://localhost:8501> and sign in. The API is up if
   <http://localhost:8501/api/health> shows `"status": "ok"`.

### Everyday use

```bash
deploy/local/run.sh up      # start (also refreshes AWS credentials)
deploy/local/run.sh status  # show which containers are running
deploy/local/run.sh down    # stop and remove the containers
```

If a step fails, the script prints what to do.

## Run it on a local Kubernetes cluster (kind)

The same stack on a local kind cluster, reached at
<http://localhost> through the Ingress — no `/etc/hosts` entry, no
self-signed certificate. `deploy/local/kind.sh` does everything: it
creates the cluster, installs the ingress controller, builds and
loads the images, creates the Secret from your `.env`, applies the
manifests, and waits for the pods.

### You need

- **Docker Desktop running** (kind runs the cluster in containers).
- **`kind` and `kubectl`** — <https://kind.sigs.k8s.io/docs/user/quick-start/#installation>
  and <https://kubernetes.io/docs/tasks/tools/>.
- **The same `deploy/local/.env`** as the container run — fill it in
  once, both scripts read it.
- **In Okta, add `http://localhost`** as a sign-in redirect URI **and**
  a Trusted Origin for the SPA app, once. (The container run uses
  `http://localhost:8501` instead — register each address you use.)

### Start

```bash
deploy/local/kind.sh up
```

Wait for `Ready: open http://localhost`.

### Use it

Open <http://localhost> and sign in. To check the API, open
<http://localhost/api/health> — it should show `"status": "ok"`.

### Stop

```bash
deploy/local/kind.sh down
```

That deletes the whole cluster, including the Postgres data and the
loaded images.

### If something goes wrong

| What you see | What to do |
| --- | --- |
| `AWS sign-in has expired` | `aws sso login --profile <your profile>`, then `kind.sh up` again |
| Okta rejects the redirect / login redirects back with an error | Add `http://localhost` in Okta (redirect URI and Trusted Origin, exactly — no path after it) |
| Anything else | Run `deploy/local/kind.sh status` and send the output |
