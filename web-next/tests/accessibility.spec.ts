import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";

const dashboard = {
  sales_today: 125000, profit_today: 25000, pending_shipments: 2,
  shipping_owed: 18000, low_stock_count: 1, batches_in_transit: 1,
  sync_exceptions: 0, journey_counts: { Pending: 2, Packed: 1 },
  sales_last_30_days: { labels: ["Mon", "Tue"], values: [50000, 75000] },
};
const staff = { id: 7, username: "operator", role: "staff", is_admin: false, is_primary_admin: false };

async function mockApi(page: Page) {
  await page.route("**/api/v1/**", async route => {
    const path = new URL(route.request().url()).pathname.replace("/api/v1", "");
    if (path === "/auth/login") return route.fulfill({ json: { token: "axe-test-token", user: staff } });
    if (path === "/auth/me") return route.fulfill({ json: staff });
    if (path === "/dashboard") return route.fulfill({ json: dashboard });
    if (path === "/notifications/diagnostic") return route.fulfill({ json: { devices: [], firebase_configured: false } });
    return route.fulfill({ json: [] });
  });
}

async function signIn(page: Page) {
  await page.goto("/webapp/");
  await page.getByLabel("Username").fill("operator");
  await page.getByLabel("Password").fill("password123");
  await page.getByRole("button", { name: "Continue to workspace" }).click();
  await expect(page.getByText("Business overview")).toBeVisible();
}

test("login screen has no WCAG A/AA accessibility violations", async ({ page }) => {
  await page.goto("/webapp/");
  const results = await new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"])
    .analyze();
  expect(results.violations).toEqual([]);
});

test("business overview has no WCAG A/AA accessibility violations", async ({ page }) => {
  await mockApi(page);
  await signIn(page);
  const results = await new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"])
    .analyze();
  expect(results.violations).toEqual([]);
});
