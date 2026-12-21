import { test, hold } from "@gymnatics/rhoai-demo-kit/recorder";
import { dashboardUrl, isRecording, openTerminal, run, softHighlight } from "../lib.js";

test.skip(!isRecording, "set DEMO_RECORD=1 to record");

test("act1", async ({ page, step }) => {
  const t = await openTerminal(page);
  try {
    await step("p1-ask-fix");
    await run(page, 'ask "Fix the failing test in /sandbox/invoice-utils. Follow the README setup first."', 60000);
    await step("p1-denied-table");
    await run(page, "show-denied.sh agent", 8000);
    await step("p1-dashboard-logs");
    await page.goto(dashboardUrl());
    await hold(2500);
    await softHighlight(page, page.getByText(/denied|logs/i), "Blocked events", 5000);
  } finally {
    t.stop();
  }
});
