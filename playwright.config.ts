import { defineConfig } from '@playwright/test';

// Video is off by default. The recorder arrives with rhoai-demo-kit v0.2.0.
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
