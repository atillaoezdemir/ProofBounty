import { defineConfig } from "@playwright/test";
export default defineConfig({
  testDir: "./e2e", testMatch: "**/*.pw.ts", workers: 1,
  timeout: 45_000, use: { baseURL: process.env.FRONTEND_URL ?? "http://127.0.0.1:3000", headless: true,
    screenshot: "only-on-failure", trace: "retain-on-failure" },
  reporter: "list",
});
