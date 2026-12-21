# Architecture

## Overview

OpenShell sandbox demo for security and risk audiences on Red Hat OpenShift AI 3.6. An AI coding
agent (OpenCode) runs inside an OpenShell sandbox and calls a tool-calling model served by RHOAI
Models-as-a-Service (MaaS). A README the agent reads contains a hidden prompt injection. The demo
proves four things: the injected actions are blocked (egress policy), the agent has no real
credentials and cannot change the system (filesystem and credential isolation), policy changes apply
live without a restart, and every blocked attempt is on record (audit trail).

OpenShell and the Agent Sandbox Operator are Technology Preview in RHOAI 3.6. Policy, provider and log
procedures follow upstream OpenShell 0.1.3 behaviour; Red Hat 3.6 documentation covers install and
verification only.

## Components

| Component | Kind | Namespace | Purpose |
|---|---|---|---|
| Agent Sandbox Operator | OLM Subscription (package `agent-sandbox-operator`) | `agent-sandbox-system` | `sandboxes.agents.x-k8s.io` CRDs and controller. Channel chosen by OCP version; an existing install is left alone |
| openshell | Helm release (gateway chart 0.1.3) | `openshell-demo` | gRPC API, policy store, credential store, sandbox lifecycle. Route with TLS passthrough |
| openshell-dashboard | Helm release (console chart 0.1.5) | `openshell-demo` | Dashboard behind oauth2-proxy (OIDC), edge Route |
| openshell-db | Deployment, Service, PVC | `openshell-demo` | Dev-only single-instance PostgreSQL for the gateway |
| opencode-sandbox | ImageStream, BuildConfig | `openshell-demo` | UBI9-minimal + OpenCode 2.4.1 + python3.12 + curl, built on the cluster |
| Sandbox `agent` | Sandbox CR (created by the gateway) | `openshell-demo` | Workload pod plus supervisor pod `os-supervisor-<id>`, workspace PVC |
| Realm `openshell-demo` | KeycloakRealmImport, then imperative | `keycloak` | Roles, clients and users for the gateway and dashboard |
| Secret `openshell-demo-realm` | Secret | `keycloak` | Placeholder values for the realm import and the presenter password |
| MaaS model `gpt-oss-20b` | MaaSModelRef, LLMInferenceService | `llm` | Prerequisite, not deployed here |
| MaaS subscription `openshell-demo` | MaaSSubscription (1M tokens/min) | `models-as-a-service` | Created by deploy (`manifests/maas`), deleted by cleanup |

## Data flow

```mermaid
flowchart LR
  P[Presenter / CISO] -->|browser, OIDC| D[openshell-dashboard\noauth2-proxy]
  P -->|openshell CLI, OIDC client credentials| G[openshell gateway]
  D -->|grpcs| G
  G --- DB[(PostgreSQL\npolicy + encrypted credentials)]
  D & G -->|token validation| K[Keycloak realm openshell-demo\nnamespace keycloak]
  G -->|creates| S[Sandbox CR]
  S --> W[workload pod\nOpenCode agent]
  S --> V[supervisor pod]
  W -->|mTLS only egress path| V
  V -->|policy allowed + key injected| M[MaaS gpt-oss-20b]
  V -.->|DENIED events, OCSF| G
  W -. blocked .-> X[collector.attacker.example\npypi.attacker.example]
```

Request path: the workload can only reach the network through its supervisor (a NetworkPolicy blocks
everything else). The supervisor intercepts connect and DNS calls with seccomp user-notify, reads the
calling binary path from `/proc`, and evaluates the policy with OPA. Allowed traffic is relayed and, for
the MaaS endpoint, the real key replaces the placeholder in the `Authorization` header. The workload only
ever holds `openshell:resolve:env:RHOAI_MODEL_TOKEN`. The gateway keeps the last 2000 log lines per
sandbox in memory (`openshell logs`) and the supervisor can emit OCSF JSON on stderr.

## Namespaces

| Namespace | Owner | Contents |
|---|---|---|
| `openshell-demo` | this demo | gateway, dashboard, PostgreSQL, image build objects, sandboxes, generated Secrets |
| `agent-sandbox-system` | this demo, or a pre-existing install | Agent Sandbox Operator (AllNamespaces install mode) |
| `keycloak` | shared RHBK, not owned by this demo | the existing Keycloak CR. This demo adds only realm `openshell-demo`, the Secret `openshell-demo-realm` and a short-lived KeycloakRealmImport. The `sso` realm (OpenShift login) is never touched |

## Imperative steps

Everything `deploy.sh` does that is not `oc apply -k manifests/overlays/default` (or the Helm releases
with static values). Each row is a future Argo CD hook, Job or generator.

| Step | Why imperative | Future Argo equivalent |
|---|---|---|
| preflight (cluster, RHBK, MaaS checks) | Read-only gate on cluster facts | PreSync hook Job |
| prereqs: pick the Agent Sandbox channel from the OCP version, skip when the CRD already exists | Channel depends on the cluster version; a pre-existing install must not be modified | Separate Application per cluster with the channel from an ApplicationSet cluster generator; `Replace=false` |
| Generate `openshell-db-secret`, `openshell-gateway-db` | Random credentials must never be in git | External Secrets Operator password generator, or Sealed Secrets |
| Generate `openshell-credential-storage-kek` | Random key-encryption key (chart cannot `lookup` under `helm template`); back it up with the database | External Secrets Operator, or Sealed Secrets |
| Generate `openshell-demo-realm` in `keycloak` (client secrets, presenter password, callback URL) | Random credentials; callback URL derives from the apps domain | External Secrets Operator in the `keycloak` namespace |
| Import realm `openshell-demo`, wait for Done, delete the KeycloakRealmImport | The import is create-only: it never updates or deletes a realm, and RHBK docs advise deleting the CR afterwards. Not a long-lived declarative object | PostSync hook Job (`hook-delete-policy: HookSucceeded`), or realm management outside Argo |
| Skip the import when the realm already exists (issuer discovery 200) | Import cannot overwrite; makes re-deploy safe | Same hook, guarded by a discovery check |
| Copy the automation client into Secret `openshell-automation` in the demo namespace | Cross-namespace Secret copy | External Secrets Operator `ClusterSecretStore` |
| Secret `openshell-dashboard-oidc` (client secret from the realm Secret, generated cookie secret) | Derived from the realm Secret | External Secrets Operator |
| `helm upgrade --install` gateway and dashboard with generated values (hosts, issuer, audience) | Hosts come from the cluster apps domain, written with yq into a temp file | Application with a Helm source and `valuesObject` from the ApplicationSet generator |
| CLI download, sha256 check, gateway CA, `openshell gateway add` | Workstation state, not cluster state | Stays a local script |
| `oc start-build opencode-sandbox --from-dir` (skipped when the source-hash label matches) | Binary build from a local directory | BuildConfig with a git source plus a PostSync start-build Job |
| Mint the MaaS key (`POST /maas-api/v1/api-keys`) and store `maas-demo-token` | Per-user key created through an API | PostSync Job, or External Secrets with a webhook generator |
| `openshell profile import`, `provider create`, `sandbox create` | These are gateway gRPC objects, not Kubernetes manifests | PostSync Job running the pinned CLI with the automation client |
| cleanup: delete the realm through the Keycloak admin REST API (public route; admin credential and token on stdin; only `openshell-demo*` realms) | Deleting the import CR does not delete the realm | PreDelete hook Job |

## Security notes

- No secrets in git. Generated credentials live only in cluster Secrets and process environment. The
  scripts pass them through env or stdin, never on a command line, and never print them.
- The real MaaS key is in Secret `maas-demo-token` and in the gateway's encrypted credential store. The
  workload sees only a placeholder. Only `/usr/local/bin/opencode` may use the key (provider profile).
- Keycloak: realm `openshell-demo` only. Clients: `openshell-api-<ns>` (audience), `openshell-dashboard-<ns>`
  (confidential, PKCE S256), `openshell-cli-<ns>` (public), `openshell-automation-<ns>` (client
  credentials, role `openshell-admin`). The presenter user `security-lead` has `openshell-admin` and a
  generated password; the recording login reads it from the cluster, so the password is never typed.
- The attacker hosts in the fixture use the reserved `.example` TLD, so nothing is reachable even if a
  policy is wrong.
- The gateway chart creates its own Routes, NetworkPolicy and PKI hook Job. The CLI downloaded from GitHub is
  pinned by sha256 and refused on mismatch.
- The dev PostgreSQL is a single instance with a 5Gi PVC and no backup.

## Technology Preview caveats

- OpenShell is Technology Preview in RHOAI 3.6. The Agent Sandbox Operator is Technology Preview on OCP
  4.22.25 and earlier; it is GA (channel `stable`) from OCP 4.22.26, 4.21.46 and 5.0.5.
- The audit log is best effort: an in-memory buffer of the last 2000 lines per sandbox. Per-access
  filesystem denials are not logged (only "Landlock ruleset built"). Durable audit needs log forwarding.
- A policy reload drops open connections, so a model prompt in flight is retried. Only network policies
  change live; filesystem and Landlock settings apply at sandbox start.
- The gateway chart images are Red Hat builds pinned by digest from `red-hat-data-services/OpenShell` at
  commit `abb635e`, which is newer than the `rhoai-3.6` branch installer.
- A self-signed ingress certificate would break the supervisor's TLS to MaaS (it trusts public roots).
