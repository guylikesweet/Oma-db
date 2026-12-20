import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Page } from "@playwright/test";

const dashboard = {
  sales_today: 125000, profit_today: 25000, pending_shipments: 2,
  shipping_owed: 18000, low_stock_count: 1, batches_in_transit: 1,
  sync_exceptions: 0, journey_counts: { Pending: 2, Packed: 1 },
  sales_last_30_days: { labels: ["Mon", "Tue"], values: [50000, 75000] },
};
const staff = { id: 7, username: "operator", role: "staff", is_admin: false, is_primary_admin: false };

async function mockApi(page: Page, account = staff) {
  await page.route("**/api/v1/**", async route => {
    const path = new URL(route.request().url()).pathname.replace("/api/v1", "");
    if (path === "/auth/login") return route.fulfill({ json: { token: "axe-test-token", user: account } });
    if (path === "/auth/me") return route.fulfill({ json: account });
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
  test.setTimeout(120_000);
  await mockApi(page);
  await signIn(page);
  const results = await new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"])
    .analyze();
  expect(results.violations).toEqual([]);
});


test("staff operational views have no WCAG A/AA accessibility violations", async ({ page }) => {
  test.setTimeout(120_000);
  await mockApi(page);
  await signIn(page);
  const tabs = ["My profile", "Products", "Sales", "Payments", "Shipping", "Shipment batches", "Deliveries", "Reports", "Team chat", "Notifications", "Settings"];
  for (const tab of tabs) {
    await page.getByRole("button", { name: new RegExp(tab + "$") }).click();
    await expect(page.locator(".welcome h1")).toBeVisible();
    const results = await new AxeBuilder({ page })
      .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"])
      .analyze();
    expect(results.violations).toEqual([]);
  }
});

test("administrator-only views have no WCAG A/AA accessibility violations", async ({ page }) => {
  test.setTimeout(120_000);
  await mockApi(page, { id: 1, username: "owner", role: "admin", is_admin: true, is_primary_admin: true });
  await signIn(page);
  for (const tab of ["Annie assistant", "Profit allocations", "Staff", "Audit log"]) {
    await page.getByRole("button", { name: new RegExp(tab + "$") }).click();
    await expect(page.locator(".welcome h1")).toBeVisible();
    const results = await new AxeBuilder({ page })
      .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"])
      .analyze();
    expect(results.violations).toEqual([]);
  }
});

test("critical operational views have no horizontal overflow at phone tablet and desktop widths", async ({ page }) => {
  test.setTimeout(120_000);
  await mockApi(page);
  await signIn(page);
  for (const tab of ["My profile", "Products", "Sales", "Payments", "Shipping", "Shipment batches", "Deliveries", "Reports", "Team chat", "Settings"]) {
    await page.getByRole("button", { name: new RegExp(tab + "$") }).click();
    for (const width of [320, 375, 768, 1440]) {
      await page.setViewportSize({ width, height: 900 });
      await expect(page.locator(".welcome h1")).toBeVisible();
      const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
      expect(overflow, tab + " overflows at " + width + "px").toBe(false);
    }
  }
});


test("workspace navigation is named, keyboard operable and announces the current page", async ({ page }) => {
  await mockApi(page);
  await signIn(page);
  const primaryNavigation = page.getByRole("navigation", { name: "Primary workspace navigation" });
  const products = primaryNavigation.getByRole("button", { name: "Products" });
  const sales = primaryNavigation.getByRole("button", { name: "Sales" });

  const overview = primaryNavigation.getByRole("button", { name: "Overview" });
  await expect(overview).toHaveAttribute("aria-current", "page");
  await products.focus();
  await expect(products).toBeFocused();
  await page.keyboard.press("Tab");
  await expect(sales).toBeFocused();
  await page.keyboard.press("Enter");

  await expect(page.locator(".welcome h1")).toHaveText("Sales management");
  await expect(sales).toHaveAttribute("aria-current", "page");
  await expect(overview).not.toHaveAttribute("aria-current", "page");
});
