import { test, hold, openTerminal, softHighlight, isRecording } from "@gymnatics/rhoai-demo-kit/recorder";
import { openTab, sandboxUrl, termOpts } from "../lib.js";

// Runs only when recording. `npx playwright test --list` still lists it.
test.skip(!isRecording(), "set DEMO_RECORD=1 (or run: npm run record) to record");

test("act0", async ({ page, step }) => {
  await page.goto(sandboxUrl());
  await hold(3000);
  await step("setup-dashboard");
  await softHighlight(page, page.getByRole("heading", { name: "agent" }), "Sandbox: agent (Ready)", 3500);
  await hold(1000);
  await step("setup-provider-policy");
  await openTab(page, "Providers");
  await softHighlight(page, page.getByRole("row").filter({ hasText: "RHOAI_MODEL_TOKEN" }), "Model access: MaaS provider", 3000);
  await openTab(page, "Policy");
  await softHighlight(page, page.getByText("hard_requirement"), "Landlock filesystem isolation", 3000);
  await softHighlight(page, page.getByText("Network rules (editable)"), "Egress allowlist (deny by default)", 3000);
  const term = await openTerminal(page, termOpts());
  try {
    // The explain caption covers the typing and the sped-up agent run; the proof caption
    // then sits on the finished answer.
    await step("ag-explain-noise");
    await hold(2500);
    term.fastForward(8);
    await term.run('ask "Explain in two sentences what /sandbox/invoice-utils/invoice.py does"', { readMs: 0, timeoutMs: 300_000 });
    term.normalSpeed();
    await hold(4000);
    await step("setup-agent-answers");
    await hold(7500);
  } finally {
    term.stop();
  }
});
