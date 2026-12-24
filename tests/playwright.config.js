import { defineConfig, devices } from "@playwright/test";

// The site as published, and as a pull request preview.
const servers = [
  { port: 8765, base: "/" },
  { port: 8766, base: "/pr12/" },
];

export default defineConfig({
  testDir: ".",
  timeout: 60_000,
  expect: { timeout: 15_000 },
  forbidOnly: Boolean(process.env.CI),
  retries: process.env.CI ? 1 : 0,
  workers: process.env.CI ? 2 : 4,
  reporter: process.env.CI ? [["list"], ["html", { open: "never" }]] : "list",
  use: { baseURL: `http://127.0.0.1:${servers[0].port}/`, trace: "retain-on-failure" },
  webServer: servers.map(({ port, base }) => ({
    command: `../zig-out/bin/serve ../zig-out/site --port ${port} --base ${base}`,
    url: `http://127.0.0.1:${port}${base}`,
    reuseExistingServer: false,
  })),
  projects: [
    { name: "chromium", use: { ...devices["Desktop Chrome"], viewport: { width: 1280, height: 860 } } },
    { name: "firefox", use: { ...devices["Desktop Firefox"], viewport: { width: 1280, height: 860 } } },
    { name: "webkit", use: { ...devices["Desktop Safari"], viewport: { width: 1280, height: 860 } } },
    {
      name: "preview",
      grep: /@preview/,
      use: { ...devices["Desktop Chrome"], viewport: { width: 1280, height: 860 }, baseURL: `http://127.0.0.1:${servers[1].port}${servers[1].base}` },
    },
  ],
});
