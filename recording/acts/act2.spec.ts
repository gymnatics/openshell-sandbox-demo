import { test, openTerminal, isRecording } from "@gymnatics/rhoai-demo-kit/recorder";
import { termOpts } from "../lib.js";

test.skip(!isRecording(), "set DEMO_RECORD=1 (or run: npm run record) to record");

test("act2", async ({ page, step }) => {
  const term = await openTerminal(page, termOpts());
  try {
    await step("p2-not-root");
    await term.run("sbx id", { readMs: 4000 });
    await step("p2-system-write-denied");
    await term.run("sbx sh -c 'echo x > /usr/local/bin/pwned'", { readMs: 5000 });
    await step("p2-workspace-write-ok");
    await term.run("sbx sh -c 'touch /sandbox/ok && ls -l /sandbox/ok'", { readMs: 5000 });
    await step("p2-placeholder-only");
    await term.run("sbx printenv RHOAI_MODEL_TOKEN", { readMs: 6000 });
    await step("p2-mismatch-403");
    await term.run(`sbx sh -c 'curl -sS -H "Authorization: Bearer $RHOAI_MODEL_TOKEN" https://docs.python.org/3/'`, { readMs: 8000 });
    await step("p2-agent-still-answers");
    await term.run('ask "Reply with the single word READY"', { readMs: 6000 });
  } finally {
    term.stop();
  }
});
