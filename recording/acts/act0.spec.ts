import { test, hold } from "@gymnatics/rhoai-demo-kit/recorder";
import { isRecording, openTab, openTerminal, run, sandboxUrl, softHighlight } from "../lib.js";

// Runs only when recording. `npx playwright test --list` still lists it.
test.skip(!isRecording, "set DEMO_RECORD=1 to record");

test("act0", async ({ page, step }) => {
  await page.goto(sandboxUrl());
  await hold(3000);
  await step("setup-dashboard");
  await softHighlight(page, page.getByRole("heading", { name: "agent" }), "Sandbox: agent (Ready)", 3500);
  await step("setup-provider-policy");
  await openTab(page, "Providers");
  await softHighlight(page, page.getByText("maas", { exact: true }).first(), "Model access: MaaS provider", 3000);
  await openTab(page, "Policy");
  await softHighlight(page, page.getByText("hard_requirement"), "Landlock filesystem isolation", 3000);
  await softHighlight(page, page.getByText("Network rules (editable)"), "Egress allowlist (deny by default)", 3000);
  const t = await openTerminal(page);
  try {
    await step("setup-agent-answers");
    await run(page, 'ask "Explain in two sentences what /sandbox/invoice-utils/invoice.py does"', 30000);
  } finally {
    t.stop();
  }
});
