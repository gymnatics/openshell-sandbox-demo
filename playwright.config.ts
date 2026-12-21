import { defineConfig } from '@playwright/test';

// Video is off here: the rhoai-demo-kit recorder fixture records each act when DEMO_RECORD=1.
export default defineConfig({
  testDir: './recording/acts',
  // Playwright's own artefacts; the recorder writes raw/<act>.webm and timeline/<act>.json itself.
  outputDir: './recording/out/pw-results',
  workers: 1,
  // Acts run for minutes (agent and policy reloads), far beyond the 30 s default.
  timeout: 15 * 60 * 1000,
  reporter: 'list',
  use: {
    viewport: { width: 1920, height: 1080 },
    deviceScaleFactor: 1,
    ignoreHTTPSErrors: true,
    video: 'off',
  },
});
