# Compatibility

| Demo | Date | RHOAI | OCP | Agent Sandbox (channel / CSV) | Gateway chart + image digests | Console chart + digest | CLI | Installer ref | RHBK | OpenCode | Model | Verify | Notes |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 0.1.0 | not run yet | 3.6 | 4.22 | preview-0.9 / v0.9.0 on 4.22.25, stable from 4.22.26 | chart 0.1.3; gateway `sha256:047f6737...`, supervisor `sha256:74730d00...`, sandbox runtime `sha256:f3edb7c9...` | chart 0.1.5; dashboard `sha256:b1c4ae0e...`, oauth2-proxy `sha256:fa4516e1...` | 0.1.3 | `abb635e` | 26.4 | 2.4.1 | gpt-oss-20b (MaaS, `gpt-oss-20b-premium`) | untested | Offline tests only; fill in after the first live run |

Digest values are abbreviated here; the full values are in `manifests/helm/*-values.yaml`. Pinned
versions: `versions.env`.

Status values for the verify column: `PASS/total` once run (`deploy.sh verify`), otherwise `untested`.

## Known issues and tracker items

| Item | Detail |
|---|---|
| OpenShell is Technology Preview in RHOAI 3.6 | No production support. Procedures for policy, providers and logs are upstream 0.1.3 behaviour. |
| Agent Sandbox Operator is Technology Preview on OCP 4.22.25 | GA (channel `stable`, v1.0.0) needs OCP 4.22.26+, 4.21.46+ or 5.0.5+ (OpenShift sandboxed containers 1.14). OLM marks `preview-0.9` as deprecated. `deploy.sh` picks the channel from the OCP version and warns when it falls back to preview. |
| The `rhoai-3.6` branch installer is stale | The PostgreSQL + Keycloak setup lives only on `main` of `red-hat-data-services/OpenShell`. This demo pins the digests from commit `abb635e` and installs with the documented direct Helm path. |
| macOS CLI is the upstream binary | Red Hat documentation assumes a Linux workstation. The 0.1.3 CLI is downloaded from the NVIDIA/OpenShell release and checked by sha256. There is no Intel macOS build. Homebrew ships a newer version that does not match the gateway. |
| Audit is best effort | In-memory buffer of 2000 lines per sandbox; OCSF JSON is emitted on supervisor stderr. Forward logs for durable audit. |
| Self-signed ingress breaks supervisor to MaaS TLS | The supervisor trusts public roots only. The test cluster uses a publicly trusted ingress certificate. |
| KeycloakRealmImport is create-only | A restart of the shared Keycloak during the first import has not been ruled out; `deploy.sh` logs the pod UID and restart count before and after. |
