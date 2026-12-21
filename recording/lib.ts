import type { Locator, Page } from "@playwright/test";
import { clearHighlight, highlight, hold, startTerm, typeHuman } from "@gymnatics/rhoai-demo-kit/recorder";

// No @types/node in this repo: read the environment through globalThis.
export const env = (globalThis as { process?: { env: Record<string, string | undefined> } }).process?.env ?? {};

/** True only when recording. Specs call test.skip(!isRecording, ...) so CI can still list them. */
export const isRecording = env.DEMO_RECORD === "1";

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

/** Highlight an element when it exists; otherwise just hold the beat (the dashboard DOM may differ). */
export async function softHighlight(page: Page, locator: Locator, label: string, ms = 3000): Promise<void> {
  try {
    await locator.first().waitFor({ timeout: 4000 });
    await highlight(page, locator.first(), label);
    await hold(ms);
    await clearHighlight(page);
  } catch {
    await hold(ms);
  }
}

/** Start the presenter terminal in the page and focus it. Call stop() in a finally block. */
export async function openTerminal(page: Page): Promise<{ stop: () => void }> {
  const t = await startTerm({ rcFile: "recording/term.rc" });
  await page.goto(t.url);
  await page.locator(".xterm-rows").first().waitFor({ timeout: 20000 });
  await page.locator(".xterm").first().click();
  await hold(1500);
  return t;
}

/** Type a command like a person, press Enter, then wait `waitMs` for the output to be readable. */
export async function run(page: Page, command: string, waitMs: number): Promise<void> {
  await typeHuman(page, command + "\n");
  await hold(waitMs);
}
