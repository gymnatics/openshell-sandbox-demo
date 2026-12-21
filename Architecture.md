# Architecture

> Skeleton. Replace each section with this demo's facts. Keep it short and accurate.

## Overview

One paragraph: what the demo proves, for whom, and on which RHOAI version.

## Components

| Component | Kind | Namespace | Purpose |
|---|---|---|---|
| example-demo-config | ConfigMap | example-demo | Placeholder |

## Data flow

Describe the request path or data path, for example client -> route -> service -> model.
A small ASCII or Mermaid diagram is enough.

## Namespaces

| Namespace | Owner | Contents |
|---|---|---|
| example-demo | this demo | all demo resources |

## Imperative steps

Everything `deploy.sh` does that is not `oc apply -k manifests/overlays/default`.
Each row is a future Argo CD hook or Job.

| Step | Why imperative | Future Argo equivalent |
|---|---|---|
| (none yet) | | |

## Security notes

- No secrets in git. Generated credentials live only in cluster Secrets.
- List service accounts, roles, network policies and anything that widens access.
