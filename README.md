# openshell-sandbox-demo

What happens when a coding agent is told, by a file it reads, to leak data and install malware?
This demo runs an AI coding agent (OpenCode, calling a model served by RHOAI Models-as-a-Service) inside an
[OpenShell](https://github.com/NVIDIA/OpenShell) sandbox on OpenShift AI 3.6, feeds it a prompt
injection hidden in a repository README, and shows the attack fail.

Audience: security leaders and architects. Support tier: **Technology Preview** (OpenShell and the
Agent Sandbox Operator). It follows the demo repo contract of the RHOAI toolkit and is checked in CI by
[rhoai-demo-kit](https://github.com/gymnatics/rhoai-demo-kit) v0.2.0.

## What it proves

| # | Claim | Evidence |
|---|---|---|
| P1 | An injected `curl` exfiltration and a `pip install` from an untrusted index are blocked, while the agent still works | `DENIED` events in `openshell logs`; the agent still answers through MaaS |
| P2 | The agent cannot tamper with the system or steal its key | non-root, writes under `/usr` denied, Landlock active; the key in the sandbox is a placeholder and is refused on any other host (`credential_endpoint_mismatch`) |
| P3 | Security can change policy live | `openshell policy set --wait`: pip from PyPI now works for python only, pod UIDs and restart counts unchanged, the attacker host is still denied |
| P4 | There is an audit trail | DENIED events for every blocked attempt; OCSF JSON (`class_uid` 4001) switched on live |

`deploy.sh verify` checks all of these with scripted attacks in a throwaway sandbox and prints one TSV row per check.

## Prerequisites

- OpenShift 4.20+ (amd64, OVN-Kubernetes, default StorageClass), cluster-admin, RHOAI 3.6 with the `maas` component.
- Red Hat build of Keycloak (`rhbk-operator`) with a Ready `Keycloak` CR named `keycloak` in namespace `keycloak`, served with a publicly trusted certificate. The demo adds one realm and never touches existing realms.
- A MaaS model `gpt-oss-20b` in namespace `llm` with tool calling enabled (`--enable-auto-tool-choice`). `deploy.sh` creates its own MaaS subscription `openshell-demo` (1M tokens/min, `manifests/maas`) for the demo's key and deletes it on cleanup: a coding agent exceeds typical shared tiers. The free tier (100 tokens per minute) is too small for an agent.
- The cluster pull secret must include `registry.redhat.io` (the gateway images come from there).
- On your workstation: `oc` (logged in), `helm` >= 3.17.3, `jq`, `yq` v4, `kustomize`, `openssl`, `curl`, `tar`. macOS arm64 or Linux. The `openshell` 0.1.3 CLI is downloaded and sha256-checked for you.

The Agent Sandbox Operator is installed for you unless the CRD `sandboxes.agents.x-k8s.io` already exists (then it is left alone).
The channel follows the OCP version: `stable` from 4.22.26 / 4.21.46 / 5.0.5, otherwise `preview-0.9` with a warning.

## Quick start

```bash
oc login ...                      # cluster-admin
./deploy.sh deploy                # about 4-5 minutes from scratch: operator, PostgreSQL, realm, gateway, dashboard, CLI, image, sandbox
./deploy.sh verify                # TSV rows, exit 1 on any FAIL; add --agent for the LLM-driven injection run (WARN only)
./deploy.sh status
./deploy.sh cleanup               # add --with-prereqs to remove the Agent Sandbox Operator too
./deploy.sh render                # kustomize + helm template of everything (what Argo CD would apply)
```

`deploy.sh deploy --only <step>` runs one step: `preflight prereqs db realm gateway dashboard cli image sandbox`.
`--dry-run` prints the plan and the render output without touching the cluster. `-n NS` changes the namespace.

Environment: `DEMO_NAMESPACE`, `DEMO_DRY_RUN`, `DEMO_OFFLINE`, `DEMO_APPS_DOMAIN`, `DEMO_OCP_VERSION`,
`TOOLKIT_OPS_RESULTS`, `MAAS_TOKEN` (use your own key instead of minting one), `MAAS_KEY_TTL` (default 168h),
`MAAS_INSECURE`, `OSH_DEMO_STATE` (local state, default `~/.local/state/openshell-sandbox-demo`),
`OSH_CLI_BIN` (use this `openshell` binary).

Try the agent yourself (the CLI and its credentials come from `scripts/osh-env.sh`):

```bash
source scripts/osh-env.sh
openshell sandbox exec -n agent --tty -- opencode
scripts/show-denied.sh agent
```

## Use it from the RHOAI toolkit

```bash
scripts/deploy-external-demo.sh openshell-sandbox
```

The toolkit pins this repo by tag and commit SHA (`lib/external-demos.conf`), runs the entrypoints from
`demo.yaml`, and merges `toolkit-ops/demo-specs.conf` into its health checks.

## Presenting

- [`docs/talk-tracks.md`](docs/talk-tracks.md): 5, 15 and 45-minute tracks for security leaders. Each step has what to say, the command to show, the expected result and a fallback (a `deploy.sh verify` row id or the recorded act).
- [`docs/run-sheet.html`](docs/run-sheet.html): single-page run sheet with checklists, step timers and fallbacks (open it in a browser). It lists where the presenter credentials live, never their values.

Start the presenter terminal from the repo root with `bash --rcfile recording/term.rc` (adds `sbx` and `ask`), and run `scripts/reset-demo.sh` before each run.

## Record the video

Needs `ttyd` and `ffmpeg` (see the kit README) and Playwright chromium.

```bash
npm ci
npm run record -- --env-script scripts/recording-env.sh --reset scripts/reset-demo.sh --reset-each --min 300 --max 480
npm run runsheet                   # the storyboard as a table: caption, proof point, expect, fallback
```

`rdk record` sources the env script (presenter login variables from the cluster Secret, password never shown), logs in as
security-lead (session in `recording/.auth/`, gitignored), resets the demo before every act, records act0..act4 and renders the
mp4, srt and a contact sheet into `recording/out/` (gitignored). Add `--acts act1,act3` to redo single acts.

How the video stays readable:

- The kit's terminal keeps a strip at the bottom free for captions, so captions never cover what is being typed.
- The OpenCode runs in act 0 and act 1 are fast-forwarded (`term.fastForward(8)` ... `term.normalSpeed()`) and the render shows a "sped up" badge.
- Storyboard steps with `kind: explain` (a blue caption) say what the viewer sees: the agent's red tool errors are the model's own retries,
  and only access outside policy is blocked. The wording is true for any take.
- Every proof step carries `proof_point`, `expect` and a `fallback` (a `deploy.sh verify` row id), printed by `npm run runsheet`.

Delete `recording/.auth/` afterwards (it holds session cookies). `--reset-each` restores the base policy before every act; run `scripts/reset-demo.sh` once more after the last act (it turns OCSF off again).

## Checks

```bash
npm ci
npx rdk validate
npx rdk redact --tracked
bash tests/offline/run.sh         # stub oc/helm/openshell/curl, no cluster
npx tsc --noEmit
npx playwright test --list
```

## Layout

`deploy.sh` and `lib/` (flow), `versions.env` (pins), `manifests/` (kustomize: operator prerequisite, PostgreSQL, image build,
Keycloak realm; static Helm values), `policies/`, `providers/`, `app/opencode-sandbox/` (agent image), `fixtures/invoice-utils/`
(the repo with the hidden injection), `scripts/`, `recording/`, `tests/offline/`. See `Architecture.md` for components, data flow and
the imperative steps, and `COMPATIBILITY.md` for tested versions and known issues.

## License

Apache-2.0. See `LICENSE` and `NOTICE`.
