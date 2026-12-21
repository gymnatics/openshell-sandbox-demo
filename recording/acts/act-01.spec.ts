import { test, expect } from '@playwright/test';

// No @types/node in this template, so read the env var through globalThis.
const env = (globalThis as { process?: { env: Record<string, string | undefined> } }).process?.env ?? {};

// Runs only when recording. `npx playwright test --list` still lists it.
test.skip(env.DEMO_RECORD !== '1', 'set DEMO_RECORD=1 to record');

test('act-01', async ({ page }) => {
  await page.setContent('<h1>example-demo</h1>');
  await expect(page.locator('h1')).toHaveText('example-demo');
});
