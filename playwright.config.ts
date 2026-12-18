import { defineConfig, devices } from '@playwright/test';

const externalBaseURL = process.env.E2E_BASE_URL;

export default defineConfig({
  testDir: './tests/e2e',
  // The isolated ERP runner seeds its own DB and runs cleanup with its own key.
  globalSetup: process.env.ERP_TEST_DB ? undefined : './tests/e2e/global-setup.ts',
  globalTeardown: process.env.ERP_TEST_DB ? undefined : './tests/e2e/global-teardown.ts',
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 2 : 0,
  workers: process.env.CI ? 1 : undefined,
  reporter: 'list',
  use: {
    baseURL: externalBaseURL ?? 'http://localhost:3000',
    // Local self-host installs use Caddy's private CA. The isolated Playwright
    // profile may exercise that explicitly selected local URL without changing
    // the user's browser trust settings.
    ignoreHTTPSErrors: Boolean(externalBaseURL),
    ...(process.env.ERP_TEST_DB ? { actionTimeout: 8000 } : {}),
    trace: 'on-first-retry',
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'] },
    },
  ],
  webServer: externalBaseURL
    ? undefined
    : {
        command: 'npm run dev',
        url: 'http://localhost:3000',
        reuseExistingServer: !process.env.CI,
        timeout: 120000,
      },
});
