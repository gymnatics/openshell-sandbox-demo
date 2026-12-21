import type { Page } from "@playwright/test";

// Presenter terminal, softHighlight, isRecording and fast-forward come from the kit
// (`openTerminal`, `softHighlight`, `isRecording` in @gymnatics/rhoai-demo-kit/recorder).
// Only the demo-specific helpers live here.

// No @types/node needed: read the environment through globalThis.
export const env = (globalThis as { process?: { env: Record<string, string | undefined>; cwd(): string } }).process?.env ?? {};

/** Repo root: acts run from it (rdk record, npx playwright test), so term.rc and scripts/ resolve. */
export const repoRoot = (): string =>
  (globalThis as { process?: { cwd(): string } }).process?.cwd() ?? ".";

/** Dashboard origin, exported by `source scripts/recording-env.sh` (RDK_LOGIN_URL). */
export function dashboardUrl(): string {
  const u = env.RDK_LOGIN_URL;
  if (!u) throw new Error("RDK_LOGIN_URL is not set: run `source scripts/recording-env.sh` first");
  return u;
}

/** Sandbox page in the OpenShell dashboard (verified on RHOAI 3.6: tabs Details, Logs, Terminal,
 *  Providers, Policy, Proposals, Services, Settings, Files). */
export function sandboxUrl(name = "agent", workspace = "default"): string {
  return dashboardUrl().replace(/\/+$/, "") + `/workspaces/${workspace}/sandboxes/${name}`;
}

/** Open a tab on the sandbox page and let it render. */
export async function openTab(page: Page, name: string, ms = 2500): Promise<void> {
  await page.getByRole("tab", { name, exact: true }).click();
  await page.waitForTimeout(ms);
}

/** Presenter terminal options shared by every act. */
export const termOpts = () => ({ rcFile: `${repoRoot()}/recording/term.rc`, cwd: repoRoot() });
