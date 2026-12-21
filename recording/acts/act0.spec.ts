import { test, hold } from "@gymnatics/rhoai-demo-kit/recorder";
import { dashboardUrl, isRecording, openTerminal, run, softHighlight } from "../lib.js";

// Runs only when recording. `npx playwright test --list` still lists it.
test.skip(!isRecording, "set DEMO_RECORD=1 to record");

test("act0", async ({ page, step }) => {
  await page.goto(dashboardUrl());
  await hold(3000);
  await step("setup-dashboard");
  await softHighlight(page, page.getByText("agent", { exact: true }), "Sandbox: agent", 3500);
  await step("setup-provider-policy");
  await softHighlight(page, page.getByText(/provider/i), "Provider: maas", 3000);
  await softHighlight(page, page.getByText(/polic/i), "Policy: base", 3000);
  const t = await openTerminal(page);
  try {
    await step("setup-agent-answers");
    await run(page, 'ask "Explain in two sentences what /sandbox/invoice-utils/invoice.py does"', 30000);
  } finally {
    t.stop();
  }
});
