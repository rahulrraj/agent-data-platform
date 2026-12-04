# Run the stack locally

## 1. Fill in `deploy/local/.env`

```bash
cp deploy/local/.env.example deploy/local/.env
```

Fill in the four values: `AWS_PROFILE`, `AUTH_ISSUER`,
`AUTH_AUDIENCE`, `OIDC_CLIENT_ID`. Or set `AUTH_DISABLED=true` and
leave the Okta values empty to skip sign-in.

## Run it in containers

```bash
deploy/local/run.sh build   # first run only
deploy/local/run.sh up
deploy/local/run.sh down
```

Open <http://localhost:8501> and sign in.

## Run it on a local Kubernetes cluster (kind)

```bash
deploy/local/kind.sh up
deploy/local/kind.sh down
```

Open <http://localhost> and sign in.
