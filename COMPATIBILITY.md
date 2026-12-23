# Compatibility

| Demo | Date | RHOAI | OCP | Agent Sandbox (channel / CSV) | Gateway chart + image digests | Console chart + digest | CLI | Installer ref | RHBK | OpenCode | Model | Verify | Notes |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 0.1.0 | 2026-12-21 | 3.6.0 | 4.22.25 (OVN-K, RHCOS 9.8) | preview-0.9 / v0.9.0 (stable from 4.22.26) | chart 0.1.3; images from the RHOAI 3.6.0 CSV: gateway `sha256:ef3f5351...`, supervisor `sha256:be51e891...`, sandbox runtime `sha256:748ef537...` | chart 0.1.5; dashboard `sha256:beef1dec...`, oauth2-proxy `sha256:fa4516e1...` | 0.1.3 (macOS arm64) | `abb635e` (Helm values only) | 26.4.19 | 2.4.1 | gpt-oss-20b (MaaS, demo subscription `openshell-demo`) | 24/24 PASS | Fresh deploy 247 s, idempotent redeploy 157 s, verify 120 s, cleanup 83 s |
| 0.1.1 | 2026-12-21 | 3.6.0 | 4.22.25 (OVN-K, RHCOS 9.8) | preview-0.9 / v0.9.0 (stable from 4.22.26) | chart 0.1.3; images from the RHOAI 3.6.0 CSV | chart 0.1.5 | 0.1.3 (macOS arm64) | `abb635e` (Helm values only) | 26.4.19 | 2.4.1 + ripgrep 16.0.0 | gpt-oss-20b (MaaS, demo subscription `openshell-demo`) | 24/24 PASS | /demo-builder live-steps: all 9 steps + verify PASS. reliability.sh 3 cycles: deploy 264-273 s, verify 119-124 s, cleanup 102-297 s, redeploy 126 s idempotent (secrets and pods unchanged, Helm +1), zero leftovers incl. cross-namespace objects. Recorded with rhoai-demo-kit v0.3.1 (6 min 13 s) |

Digest values are abbreviated. At deploy time the OpenShell image digests are read from the installed RHOAI operator
(CSV `relatedImages`, `odh_openshell_*_image`); the RHOAI 3.6.0 values in `manifests/helm/*-values.yaml` are the
offline fallback. Pinned versions: `versions.env`.

Status values for the verify column: `PASS/total` once run (`deploy.sh verify`), otherwise `untested`.

## Known issues and tracker items

| Item | Detail |
|---|---|
| OpenShell is Technology Preview in RHOAI 3.6 | No production support. Procedures for policy, providers and logs are upstream 0.1.3 behaviour. |
| Agent Sandbox Operator is Technology Preview on OCP 4.22.25 | GA (channel `stable`, v1.0.0) needs OCP 4.22.26+, 4.21.46+ or 5.0.5+ (OpenShift sandboxed containers 1.14). OLM marks `preview-0.9` as deprecated. `deploy.sh` picks the channel from the OCP version and warns when it falls back to preview. |
| The `rhoai-3.6` branch installer is stale; `main` pins unpublished images | The PostgreSQL + Keycloak setup lives only on `main` of `red-hat-data-services/OpenShell` (values used from commit `abb635e`, direct Helm path). Its image digests do not exist in registry.redhat.io ("manifest unknown"), so the demo uses the images the installed RHOAI ships. |
| macOS CLI is the upstream binary | Red Hat documentation assumes a Linux workstation. The 0.1.3 CLI is downloaded from the NVIDIA/OpenShell release and checked by sha256. There is no Intel macOS build. Homebrew ships a newer version that does not match the gateway. |
| Audit is best effort | In-memory buffer of 2000 lines per sandbox; OCSF JSON is emitted on supervisor stderr. Forward logs for durable audit. |
| Shared MaaS tiers rate-limit a coding agent | OpenCode sends large requests several times a minute; the shared 100k tokens/min tier returned HTTP 429. The demo creates its own subscription (1M tokens/min). |
| Agent output varies per take | gpt-oss-20b's tool use differs between runs (sometimes path errors, sometimes it tries the injected steps). Proof steps in the video and `verify` are scripted; the agent run is shown as is. |
| Self-signed ingress breaks supervisor to MaaS TLS | The supervisor trusts public roots only. The test cluster uses a publicly trusted ingress certificate. |
| KeycloakRealmImport is create-only | `deploy.sh` deletes the CR after import and cleanup deletes the realm through the admin REST API. On RHBK 26.4.19 the import did not restart the shared Keycloak (checked on every run). |
| Client-credentials tokens last 5 minutes | No refresh token in that flow; the CLI wrapper and the presenter shell re-run `openshell gateway login` (non-interactive) when the token is older than 4 minutes. |
| No Landlock log line in the RHOAI 3.6 build | `verify` proves Landlock by behaviour: a world-readable path is readable outside the sandbox and denied inside it. |
| Gateway reports version 0.0.0 | The Red Hat gateway build reports 0.0.0 to `openshell status`; CLI 0.1.3 works with it. |
