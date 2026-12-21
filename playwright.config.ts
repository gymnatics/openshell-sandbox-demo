import { defineConfig } from '@playwright/test';

// Video is off here: the rhoai-demo-kit recorder fixture records each act when DEMO_RECORD=1.
export default defineConfig({
  testDir: './recording/acts',
  outputDir: './recording/out/raw',
  workers: 1,
  reporter: 'list',
  use: {
    viewport: { width: 1920, height: 1080 },
    deviceScaleFactor: 1,
    ignoreHTTPSErrors: true,
    video: 'off',
  },
});
