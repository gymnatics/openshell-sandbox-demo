# rhoai-demo-template

Template for a self-contained Red Hat OpenShift AI demo repository. It follows the demo repo
contract used by the RHOAI toolkit and is checked in CI by
[rhoai-demo-kit](https://github.com/gymnatics/rhoai-demo-kit) (pinned to v0.2.0).

## Use the template

```bash
gh repo create <name> --public --template gymnatics/rhoai-demo-template --clone
cd <name>
npm install            # only needed for rdk, tsc and Playwright, never for deploy.sh
```

1. Fill in `demo.yaml` (`name`, `version`, `description`, `rhoai`, `namespaces`, `entrypoints`).
   `name` must match the toolkit registry name. The tag `vX.Y.Z` must equal `version`.
2. Replace the placeholder manifests under `manifests/` and the steps in `deploy.sh`.
3. Write `PRD.md` and `Decisions.md` locally. Both are gitignored. Keep the canonical copies in
   `~/.claude/plans/demos/<name>/` and symlink them into the repo.
4. Fill in `Architecture.md` (list every imperative step) and `COMPATIBILITY.md`.
5. Edit `recording/storyboard.yaml` and `recording/acts/*.spec.ts`.
6. Register the demo in the toolkit `lib/external-demos.conf` with its tag and commit SHA.

## Entrypoints

```bash
./deploy.sh deploy   [-n NS] [--dry-run] [--only STEP]
./deploy.sh verify   [-n NS]       # TSV rows: area<TAB>id<TAB>STATUS<TAB>msg<TAB>hint, rc 1 on FAIL
./deploy.sh cleanup  [-n NS]       # idempotent
./deploy.sh status   [-n NS]
./deploy.sh render                 # kustomize build of the overlay (what Argo CD would apply)
```

Environment: `DEMO_NAMESPACE`, `DEMO_DRY_RUN`, `DEMO_OFFLINE`, `DEMO_APPS_DOMAIN`, `DEMO_OVERLAY`,
`TOOLKIT_OPS_RESULTS`. The script needs only bash 3.2+, `oc` and `kustomize`.

## Checks

```bash
npm ci
npx rdk validate
npx rdk redact --tracked
bash tests/offline/run.sh
npx tsc --noEmit
npx playwright test --list
kustomize build manifests/overlays/default
```

Video recording support (`rdk login`, `rdk term`) arrives with kit v0.2.0. Recordings and
planning docs are never committed (see `.gitignore`).

## License

Apache-2.0. See `LICENSE` and `NOTICE`.
