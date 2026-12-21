import { mkdirSync, readFileSync, rmSync } from "node:fs";
import { dirname, resolve } from "node:path";
import type { Locator, Page } from "@playwright/test";
import { clearHighlight, highlight, hold, startTerm, typeHuman } from "@gymnatics/rhoai-demo-kit/recorder";

// No @types/node in this repo: read the environment through globalThis.
export const env = (globalThis as { process?: { env: Record<string, string | undefined> } }).process?.env ?? {};

/** True only when recording. Specs call test.skip(!isRecording, ...) so CI can still list them. */
export const isRecording = env.DEMO_RECORD === "1";

/** Dashboard origin, exported by `source scripts/recording-env.sh` (RDK_LOGIN_URL). */
/** Local file bumped by the presenter shell every time its prompt returns (see recording/term.rc). */
const PROMPT_STAMP = resolve("recording/out/.prompt-stamp");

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
  rmSync(PROMPT_STAMP, { force: true });
  mkdirSync(dirname(PROMPT_STAMP), { recursive: true });
  const t = await startTerm({ rcFile: "recording/term.rc", env: { OSH_PROMPT_STAMP: PROMPT_STAMP } });
  await page.goto(t.url);
  await page.locator(".xterm-rows").first().waitFor({ timeout: 20000 });
  await page.locator(".xterm").first().click();
  // The presenter shell sources osh-env.sh (several oc calls) before its first prompt: wait for that
  // prompt to write the stamp, otherwise its arrival would look like "the first command finished".
  const deadline = Date.now() + 60_000;
  while (Date.now() < deadline && promptStamp() === "") await page.waitForTimeout(300);
  if (promptStamp() === "") throw new Error("presenter shell did not show a prompt within 60 s (check recording/term.rc)");
  await hold(1500);
  return t;
}

/** Type a command like a person, press Enter, then wait `waitMs` for the output to be readable. */
function promptStamp(): string {
  try { return readFileSync(PROMPT_STAMP, "utf8").trim(); } catch { return ""; }
}

/** Type a command, wait until the shell prompt returns (term.rc bumps OSH_PROMPT_STAMP from
 *  PROMPT_COMMAND; invisible on screen), then hold so the viewer can read the output.
 *  Never types over a running command. `maxMs` caps the wait. */
export async function run(page: Page, command: string, waitMs: number, maxMs = 300_000): Promise<void> {
  const before = promptStamp();
  await typeHuman(page, command + "\n");
  const deadline = Date.now() + maxMs;
  while (Date.now() < deadline && promptStamp() === before) await page.waitForTimeout(400);
  if (promptStamp() === before) throw new Error(`command did not finish within ${maxMs} ms: ${command}`);
  // Reading time after the output appears (older specs passed command durations here; cap them).
  await hold(Math.min(waitMs, 7000));
}
