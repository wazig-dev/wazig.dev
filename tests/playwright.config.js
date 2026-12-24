import { defineConfig, devices } from "@playwright/test";

// The site as published, and as a pull request preview.
const servers = [
  { port: 8765, base: "/" },
  { port: 8766, base: "/pr12/" },
];

const linuxCI = Boolean(process.env.CI) && process.platform === "linux";
const viewport = { width: 1280, height: 860 };

// Without a GPU, Chromium draws with SwiftShader, at one frame per second.
// Mesa, which the other browsers use on Linux, is twenty times as fast.
const chromium = {
  ...devices["Desktop Chrome"],
  viewport,
  ...(linuxCI && { channel: "chromium", launchOptions: { args: ["--use-angle=gl-egl", "--ignore-gpu-blocklist"] } }),
};

export default defineConfig({
  testDir: ".",
  timeout: process.env.CI ? 120_000 : 60_000,
  expect: { timeout: process.env.CI ? 60_000 : 15_000 },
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
    { name: "chromium", use: chromium },
    {
      name: "firefox",
      // On Linux, Firefox only has WebGL with a display. CI runs the tests
      // under xvfb-run, which is one that nobody sees.
      use: { ...devices["Desktop Firefox"], viewport, headless: !linuxCI },
    },
    { name: "webkit", use: { ...devices["Desktop Safari"], viewport } },
    {
      name: "preview",
      grep: /@preview/,
      use: { ...chromium, baseURL: `http://127.0.0.1:${servers[1].port}${servers[1].base}` },
    },
  ],
});
