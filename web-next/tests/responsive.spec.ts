import { expect, test } from "@playwright/test";

test("mobile workspace remains navigable without horizontal overflow", async ({ page }) => {
  const user = { id: 7, username: "operator", role: "staff", is_admin: false, is_primary_admin: false };
  await page.route("**/api/v1/**", async route => {
    const path = new URL(route.request().url()).pathname.replace("/api/v1", "");
    if (path === "/auth/login") {
      return route.fulfill({ json: { token: "mobile-test-token", user } });
    }
    if (path === "/auth/me") return route.fulfill({ json: user });
    if (path === "/dashboard") {
      return route.fulfill({ json: {
        sales_today: 125000, profit_today: 25000, pending_shipments: 2,
        shipping_owed: 18000, low_stock_count: 1, batches_in_transit: 1,
        sync_exceptions: 0, journey_counts: { Pending: 2 },
        sales_last_30_days: { labels: ["Mon"], values: [50000] },
      } });
    }
    if (path === "/products" || path === "/sales" || path === "/chat/messages") {
      return route.fulfill({ json: [] });
    }
    return route.fulfill({ json: [] });
  });

  await page.goto("/webapp/");
  await page.getByLabel("Username").fill("operator");
  await page.getByLabel("Password").fill("password123");
  await page.getByRole("button", { name: "Continue to workspace" }).click();
  await expect(page.getByText("Business overview")).toBeVisible();

  for (const width of [360, 390, 412, 768]) {
    await page.setViewportSize({ width, height: 844 });
    await expect(page.getByText("Business overview")).toBeVisible();
    const overflow = await page.evaluate(
      () => document.documentElement.scrollWidth > window.innerWidth,
    );
    expect(overflow, `horizontal overflow at ${width}px`).toBe(false);
  }

  const salesNavigation = page.getByRole("button", { name: /Sales/ }).first();
  await expect(salesNavigation).toBeVisible();
  await salesNavigation.focus();
  await expect(salesNavigation).toBeFocused();
  const navigationTarget = await salesNavigation.boundingBox();
  expect(navigationTarget, "Sales navigation must have a visible hit area").not.toBeNull();
  expect(navigationTarget!.height, "Sales navigation hit target is too small").toBeGreaterThanOrEqual(36);

  await page.keyboard.press("Tab");
  const focusStyle = await page.evaluate(() => {
    const element = document.activeElement;
    if (!(element instanceof HTMLElement)) return null;
    const style = getComputedStyle(element);
    return { outlineStyle: style.outlineStyle, outlineWidth: style.outlineWidth };
  });
  expect(focusStyle).not.toBeNull();
  expect(focusStyle!.outlineStyle).not.toBe("none");
  expect(parseFloat(focusStyle!.outlineWidth)).toBeGreaterThanOrEqual(2);
});
