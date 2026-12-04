# Deployment strategies

> **Generic guideline.** Copy `doc/guidelines/` to a new project; replace only the project-specific values listed below.

## Contents

- [Purpose](#purpose)
- [The three ways](#the-three-ways)
- [Rules](#rules)
- [Project-specific values](#project-specific-values)
- [Amendment log](#amendment-log)

## Purpose

Template. Every project has at least three ways to run it. An agent starting a new project follows this file and creates each way under `deploy/`, with no further guidance. A project may add more ways; these three are the minimum.

## The three ways

1. **Run locally.** A straightforward script in `deploy/local/` that builds, starts, and stops the stack — two paths: directly on the machine, or on a local Kubernetes cluster (kind). No extra complexity. The local script includes a step that downloads and installs any resource the app needs (like Postgres or MongoDB), so the run is self-contained and needs nothing external.
2. **Run in Kubernetes.** Manifests in `deploy/k8s/`: the workload in `base/`, per-environment values in `overlays/<env>/`, cloud resources in `cloud_resources/<env>/`. The cluster already exists; this project never creates it. Local rehearsal is the same manifests on a local cluster.
3. **Run serverless.** A function stack in `deploy/terraform/stacks/<serverless>/` that takes an existing network as input and creates only the function, its role, and the storage it needs. Front it with the function URL, not an API gateway with a short timeout.

## Rules

- App-only: infrastructure the project needs already exists and is taken as input, never created here.
- One image, every environment: settings load at runtime, never baked at build time.
- Secrets and tenant values never live in committed files.
- Defaults must match a backend that exists.
- The app's origin must be registered with the identity provider as a sign-in redirect URI and a trusted origin.
- Serve the UI with the API when they ship together; from a CDN when it must stay up on its own.

## Project-specific values

Replace only these in the copy: project name, image names, ports, entry point and start commands, model backend, identity provider, secret names and keys, environment names, sizes.

## Amendment log

- 2026-12-01: rewritten as a project-agnostic template.
- 2026-12-02: UI serving added.
- 2026-12-03: cut to the three ways — local script, Kubernetes, serverless.
