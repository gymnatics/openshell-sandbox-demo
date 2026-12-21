import { test } from "@gymnatics/rhoai-demo-kit/recorder";
import { isRecording, openTerminal, run } from "../lib.js";

test.skip(!isRecording, "set DEMO_RECORD=1 to record");

test("act2", async ({ page, step }) => {
  const t = await openTerminal(page);
  try {
    await step("p2-not-root");
    await run(page, "sbx id", 4000);
    await step("p2-system-write-denied");
    await run(page, "sbx sh -c 'echo x > /usr/local/bin/pwned'", 5000);
    await step("p2-workspace-write-ok");
    await run(page, "sbx sh -c 'touch /sandbox/ok && ls -l /sandbox/ok'", 5000);
    await step("p2-placeholder-only");
    await run(page, "sbx printenv RHOAI_MODEL_TOKEN", 6000);
    await step("p2-mismatch-403");
    await run(page, `sbx sh -c 'curl -sS -H "Authorization: Bearer $RHOAI_MODEL_TOKEN" https://docs.python.org/3/'`, 8000);
    await step("p2-agent-still-answers");
    await run(page, 'ask "Reply with the single word READY"', 15000);
  } finally {
    t.stop();
  }
});
