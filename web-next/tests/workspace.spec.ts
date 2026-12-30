import { expect, test, type Page } from "@playwright/test";

const dashboard = {
  sales_today: 125000,
  profit_today: 25000,
  pending_shipments: 2,
  shipping_owed: 18000,
  low_stock_count: 1,
  batches_in_transit: 1,
  sync_exceptions: 0,
  journey_counts: { Pending: 2, Packed: 1 },
  sales_last_30_days: { labels: ["Mon", "Tue"], values: [50000, 75000] },
};
const staff = { id: 7, username: "operator", role: "staff", is_admin: false, is_primary_admin: false };
const admin = { id: 1, username: "owner", role: "admin", is_admin: true, is_primary_admin: true };
const allocationSummary = {
  period: "2026-12",
  status: "outstanding",
  totals: { eligible_profit: 1000, owner_salary: 500, business_growth: 300, tax_emergency: 200 },
  outstanding: { owner_salary: 500, business_growth: 300, tax_emergency: 200 },
  allocations: [{ sale_id: 99, order_id: "OMA-99", customer_name: "Ada", completed_at: "2026-12-12T12:00:00", eligible_profit: 1000, carried_forward: false }],
  disbursements: {},
};

async function mockApi(page: Page, user = staff, requests: string[] = []) {
  await page.route("**/api/v1/**", async route => {
    const request = route.request();
    const url = new URL(request.url());
    const path = url.pathname.replace("/api/v1", "");
    requests.push(request.method() + " " + path);
    if (path === "/auth/login" && request.method() === "POST") {
      const loginUser = request.postDataJSON()?.username === "owner" ? admin : user;
      return route.fulfill({ json: { token: "test-token", user: loginUser } });
    }
    if (path === "/auth/me") return route.fulfill({ json: user });
    if (path === "/dashboard") return route.fulfill({ json: dashboard });
    if (path === "/reports/sales") return route.fulfill({ json: { totals: { subtotal: 1000, total: 1150, estimated_shipping: 150, actual_shipping: 100, cogs: 600, gross_profit: 400, gross_margin_percent: 40, net_profit: 300 }, sales: [] } });
    if (path.startsWith("/admin/profit-allocations/")) {
      if (request.method() === "POST" && path.endsWith("/disburse")) {
        const bucket = request.postDataJSON()?.bucket;
        return route.fulfill({ json: {
          ...allocationSummary,
          status: "sent_to_accounts",
          disbursements: {
            [bucket]: { amount: 500, account: "Oma Bank", reference: "TRF-01", status: "sent_to_accounts", sent_to_accounts_at: "2026-12-20T12:00:00", sent_to_accounts_by: "owner" },
          },
          awaiting_dispense: { [bucket]: 500 },
        } });
      }
      if (request.method() === "POST" && path.endsWith("/dispense")) {
        const bucket = request.postDataJSON()?.bucket;
        return route.fulfill({ json: {
          ...allocationSummary,
          status: "partially_dispensed",
          disbursements: {
            [bucket]: { amount: 500, account: "Oma Bank", reference: "TRF-01", status: "dispensed", sent_to_accounts_at: "2026-12-20T12:00:00", sent_to_accounts_by: "owner", dispensed_at: "2026-12-21T12:00:00", dispensed_by: "owner" },
          },
          awaiting_dispense: { [bucket]: 0 },
        } });
      }
      return route.fulfill({ json: allocationSummary });
    }
    if (path === "/products") {
      return route.fulfill({ json: [
        { id: 1, name: "Product A", sku: "A-1", selling_price: 1000, stock: 20, length_cm: 10, width_cm: 20, height_cm: 30, actual_weight_kg: 2, cbm: 0.006, volumetric_kg: 1.2, supplier_cost: 500, inbound_shipping_cost: 100, cost: 600, markup_percent: 40 },
        { id: 2, name: "Product B", sku: "B-1", selling_price: 2500, stock: 8 },
      ] });
    }
    if (path.startsWith("/sales") && request.method() === "GET") return route.fulfill({ json: [] });
    if (path === "/profile" && request.method() === "PATCH") {
      const body = request.postDataJSON();
      return route.fulfill({ json: { username: body.username } });
    }
    if (path === "/chat/messages" || path === "/users" || path === "/audit") return route.fulfill({ json: [] });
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

test("staff sign-in opens the live workspace and hides administrator navigation", async ({ page }) => {
  await mockApi(page);
  await signIn(page);
  await expect(page.getByText("Sales today")).toBeVisible();
  await expect(page.getByRole("button", { name: "Staff" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Audit log" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Annie assistant" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Profit allocations" })).toHaveCount(0);
});

test("valid staff session restores after a page reload", async ({ page }) => {
  await mockApi(page);
  await signIn(page);
  expect(await page.evaluate(() => sessionStorage.getItem("oma_web_session_token"))).toBe("test-token");
  await page.reload();
  await expect(page.getByText("Business overview")).toBeVisible();
});

test("sign out clears the browser session token", async ({ page }) => {
  await mockApi(page);
  await signIn(page);
  await page.getByRole("button", { name: "Sign out" }).click();
  await expect(page.getByLabel("Username")).toBeVisible();
  expect(await page.evaluate(() => sessionStorage.getItem("oma_web_session_token"))).toBeNull();
});

test("primary administrator receives owner-only and administration navigation", async ({ page }) => {
  await mockApi(page, admin);
  await signIn(page);
  await expect(page.getByRole("button", { name: "Staff" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Audit log" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Annie assistant" })).toBeVisible();
});

test("username capitalization and role badge stay consistent on dashboard and profile", async ({ page }) => {
  await mockApi(page, staff);
  await signIn(page);
  await expect(page.getByRole("img", { name: "OmaBuy with shopping cart" })).toBeVisible();
  await expect(page.locator(".user-chip .user-identity strong")).toHaveText("Operator");
  await expect(page.locator(".user-chip .role-badge")).toHaveText("STAFF");
  await page.getByRole("button", { name: "My profile" }).click();
  await expect(page.locator(".detail-grid .user-identity strong")).toHaveText("Operator");
  await expect(page.locator(".detail-grid .role-badge")).toHaveText("STAFF");
});

test("primary administrator badge is superior and consistent across overview and profile", async ({ page }) => {
  await mockApi(page, admin);
  await signIn(page);
  await expect(page.locator(".user-chip .user-identity strong")).toHaveText("Owner");
  await expect(page.locator(".user-chip .role-badge")).toHaveText("PRIMARY ADMIN");
  await page.getByRole("button", { name: "My profile" }).click();
  await expect(page.locator(".detail-grid .user-identity strong")).toHaveText("Owner");
  await expect(page.locator(".detail-grid .role-badge")).toHaveText("PRIMARY ADMIN");
});

test("administrator can review and independently record a profit allocation transfer", async ({ page }) => {
  const requests: string[] = [];
  await mockApi(page, admin, requests);
  await signIn(page);
  await page.getByRole("button", { name: "Profit allocations" }).click();
  await expect(page.getByText("Eligible net profit")).toBeVisible();
  await expect(page.locator(".allocation-card").first().getByText("Owner salary · 50%")).toBeVisible();
  await page.getByLabel("Destination account / recipient").first().fill("Oma Bank");
  await page.getByLabel("Transfer reference").first().fill("TRF-01");
  await page.getByRole("button", { name: "Mark sent to accounts" }).first().click();
  await expect(page.getByText("Owner salary marked sent to accounts.")).toBeVisible();
  await expect(page.locator(".allocation-card").first().getByText("SENT TO ACCOUNTS")).toBeVisible();
  page.once("dialog", dialog => dialog.accept());
  await page.getByRole("button", { name: "Confirm dispensed" }).first().click();
  await expect(page.locator(".allocation-card").first().getByText("DISPENSED")).toBeVisible();
  const period = new Date();
  const key = `${period.getFullYear()}-${String(period.getMonth()+1).padStart(2,"0")}`;
  expect(requests).toContain(`POST /admin/profit-allocations/${key}/disburse`);
  expect(requests).toContain(`POST /admin/profit-allocations/${key}/dispense`);
});

test("administrator sales reports show profit reconciliation totals", async ({ page }) => {
  await mockApi(page, admin);
  await signIn(page);
  await page.getByRole("button", { name: "Reports" }).click();
  await expect(page.getByText("Cost of goods")).toBeVisible();
  await expect(page.getByText("Gross profit")).toBeVisible();
  await expect(page.getByText("Net profit")).toBeVisible();
});

test("staff sales reports do not reveal internal profit reconciliation totals", async ({ page }) => {
  await mockApi(page, staff);
  await signIn(page);
  await page.getByRole("button", { name: "Reports" }).click();
  await expect(page.getByText("Cost of goods")).toHaveCount(0);
  await expect(page.getByText("Gross profit")).toHaveCount(0);
  await expect(page.getByText("Net profit")).toHaveCount(0);
});

test("product detail view exposes shipping measurements without leaking internal costs to staff", async ({ page }) => {
  await mockApi(page, staff);
  await signIn(page);
  await page.getByRole("button", { name: "Products" }).click();
  await page.getByText("View product details").first().click();
  await expect(page.getByText("Dimensions").first()).toBeVisible();
  await expect(page.getByText("10 × 20 × 30 cm").first()).toBeVisible();
  await expect(page.getByText("Volumetric weight").first()).toBeVisible();
  await expect(page.getByText("Supplier cost").first()).toHaveCount(0);
});

test("administrator product details include internal cost fields", async ({ page }) => {
  await mockApi(page, admin);
  await signIn(page);
  await page.getByRole("button", { name: "Products" }).click();
  await page.getByText("View product details").first().click();
  await expect(page.getByText("Supplier cost").first()).toBeVisible();
  await expect(page.getByText("Inbound shipping").first()).toBeVisible();
  await expect(page.getByText("Landed cost").first()).toBeVisible();
});

test("sale entry supports multiple item lines and customer delivery details", async ({ page }) => {
  await mockApi(page);
  await signIn(page);
  await page.getByRole("button", { name: /Sales/ }).first().click();
  await page.getByPlaceholder("Customer name").fill("Test Customer");
  await page.getByPlaceholder("Customer phone").fill("08000000000");
  await page.getByPlaceholder("Delivery address").fill("12 Test Street");
  await page.getByPlaceholder("City").fill("Lagos");
  await page.getByPlaceholder("State").fill("Lagos");
  const selects = page.getByRole("combobox");
  await selects.nth(1).selectOption("1");
  await page.getByPlaceholder("Quantity").fill("2");
  await page.getByRole("button", { name: "Add item to sale" }).click();
  await selects.nth(1).selectOption("2");
  await page.getByPlaceholder("Quantity").fill("1");
  await page.getByRole("button", { name: "Add item to sale" }).click();
  await expect(page.getByRole("cell", { name: "Product A" })).toBeVisible();
  await expect(page.getByRole("cell", { name: "Product B" })).toBeVisible();
  await expect(page.locator(".table-wrap tbody tr")).toHaveCount(2);
  await expect(page.getByText("Items total:")).toBeVisible();
});

test("profile updates use the authenticated self-profile endpoint", async ({ page }) => {
  const requests: string[] = [];
  await mockApi(page, staff, requests);
  await signIn(page);
  await page.getByRole("button", { name: "My profile" }).click();
  await page.getByLabel("Username").fill("operator-new");
  await page.getByRole("button", { name: "Save profile" }).click();
  await expect.poll(() => requests.includes("PATCH /profile")).toBe(true);
  expect(requests.some(item => item === "PATCH /users/7")).toBe(false);
});

test("an expired restored session returns to sign-in", async ({ page }) => {
  await page.addInitScript(() => sessionStorage.setItem("oma_web_session_token", "expired-token"));
  await page.route("**/api/v1/auth/me", route => route.fulfill({
    status: 401,
    contentType: "application/json",
    body: JSON.stringify({ error: "Session expired." }),
  }));
  await page.goto("/webapp/");
  await expect(page.getByRole("button", { name: "Continue to workspace" })).toBeVisible();
  await expect(page.getByText("Session expired.")).toBeVisible();
});

test("same offline operation ID is stored independently for two staff accounts", async ({ page }) => {
  await page.addInitScript(() => { Date.now = () => 123456789; Math.random = () => 0.25; });
  await page.route("**/api/v1/**", async route => {
    const request = route.request();
    const path = new URL(request.url()).pathname.replace("/api/v1", "");
    if (path === "/auth/login") {
      const second = request.postDataJSON()?.username === "second";
      const account = second ? { ...staff, id: 8, username: "second" } : staff;
      return route.fulfill({ json: { token: "account-token-" + account.id, user: account } });
    }
    if (path === "/auth/me") {
      const second = (request.headers()["authorization"] || "").endsWith("8");
      return route.fulfill({ json: second ? { ...staff, id: 8, username: "second" } : staff });
    }
    if (path === "/dashboard") return route.fulfill({ json: dashboard });
    if (path === "/products") return route.fulfill({ json: [{ id: 1, name: "Product A", sku: "A-1", selling_price: 1000, stock: 20 }] });
    if (path === "/sales" && request.method() === "POST") return route.abort();
    return route.fulfill({ json: [] });
  });
  async function login(username: string) {
    await page.getByLabel("Username").fill(username);
    await page.getByLabel("Password").fill("password123");
    await page.getByRole("button", { name: "Continue to workspace" }).click();
    await expect(page.getByText("Business overview")).toBeVisible();
  }
  async function queueSale(customer: string) {
    await page.getByRole("button", { name: /Sales/ }).first().click();
    await page.getByPlaceholder("Customer name").fill(customer);
    await page.getByPlaceholder("Customer phone").fill("08000000001");
    await page.getByRole("combobox").nth(1).selectOption("1");
    await page.getByPlaceholder("Quantity").fill("1");
    await page.getByRole("button", { name: "Add item to sale" }).click();
    await page.getByRole("button", { name: "Create sale" }).click();
    await expect(page.getByText("Unpaid sale saved on this device. It will sync when the connection returns.")).toBeVisible();
    await expect(page.getByText("Offline sales awaiting sync · 1")).toBeVisible();
  }
  await page.goto("/webapp/");
  await login("operator");
  await queueSale("First account sale");
  await page.getByRole("button", { name: "Sign out" }).click();
  await login("second");
  await queueSale("Second account sale");
  await page.getByRole("button", { name: "Sign out" }).click();
  await login("operator");
  await expect(page.getByText("First account sale")).toBeVisible();
  await expect(page.getByText("Second account sale")).toHaveCount(0);
  await page.getByRole("button", { name: "Sign out" }).click();
  await login("second");
  await expect(page.getByText("Second account sale")).toBeVisible();
  await expect(page.getByText("First account sale")).toHaveCount(0);
});
test("unpaid sales queue offline and remain scoped to the original staff account", async ({ page, context }) => {
  await mockApi(page);
  await signIn(page);
  await page.getByRole("button", { name: /Sales/ }).first().click();
  await page.getByPlaceholder("Customer name").fill("Offline Customer");
  await page.getByPlaceholder("Customer phone").fill("08000000001");
  await page.getByRole("combobox").nth(1).selectOption("1");
  await page.getByPlaceholder("Quantity").fill("1");
  await page.getByRole("button", { name: "Add item to sale" }).click();
  await page.route("**/api/v1/sales", route => route.request().method() === "POST" ? route.abort() : route.continue());
  await page.getByRole("button", { name: "Create sale" }).click();
  await expect(page.getByText("Unpaid sale saved on this device. It will sync when the connection returns.")).toBeVisible();
  await expect(page.getByText(/Offline sales awaiting sync/)).toBeVisible();

  await context.setOffline(true);
  await page.getByRole("button", { name: /Sign out|Log out/ }).click();
  await expect(page.getByRole("button", { name: "Continue to workspace" })).toBeVisible();
  await context.setOffline(false);
  await page.getByLabel("Username").fill("owner");
  await page.getByLabel("Password").fill("password123");
  await page.getByRole("button", { name: "Continue to workspace" }).click();
  await expect(page.getByText("Business overview")).toBeVisible();
  await expect(page.getByText(/Offline sales awaiting sync/)).toHaveCount(0);
});

test("workspace has no page-level horizontal overflow at phone, tablet and desktop widths", async ({ page }) => {
  await mockApi(page);
  await signIn(page);
  for (const width of [375, 768, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    await expect(page.getByText("Business overview")).toBeVisible();
    const diagnostic = await page.evaluate(() => ({overflow:document.documentElement.scrollWidth>window.innerWidth,offenders:[...document.querySelectorAll("body *")].map(el=>{const r=el.getBoundingClientRect();return {tag:el.tagName,className:typeof el.className==="string"?el.className:"",text:(el.textContent||"").trim().slice(0,50),left:Math.round(r.left),right:Math.round(r.right),width:Math.round(r.width)};}).filter(x=>x.right>window.innerWidth+1||x.left< -1).slice(0,20)}));
    expect(diagnostic.overflow, "page should not overflow horizontally at " + width + "px: " + JSON.stringify(diagnostic.offenders)).toBe(false);
  }
  const salesNav = page.getByRole("button", { name: /Sales/ }).first();
  await salesNav.focus();
  await expect(salesNav).toBeFocused();
});

test("shipment batch selection includes eligible sales beyond the first 500 records", async ({ page }) => {
  await mockApi(page);
  const offsets: number[] = [];
  await page.route("**/api/v1/sales?limit=500*", async route => {
    const url = new URL(route.request().url());
    const offset = Number(url.searchParams.get("offset") || 0);
    offsets.push(offset);
    const count = offset === 0 ? 500 : 1;
    const sales = Array.from({ length: count }, (_, index) => {
      const id = offset + index + 1;
      return {
        id, order_id: "OMB-" + id, customer_name: "Customer " + id,
        sale_type: "preorder", order_status: "New", payment_status: "Pending",
        batch_id: null, shipping_payment_settled: false, delivery_id: null,
        items: [],
      };
    });
    await route.fulfill({ json: sales });
  });
  await signIn(page);
  await page.getByRole("button", { name: "Shipment batches" }).click();
  await expect(page.getByText("Eligible preorder sales · 501")).toBeVisible();
  await expect(page.getByText("Customer 501")).toBeVisible();
  expect(offsets).toEqual([0, 500]);
});

test("sales history paginates beyond the first 100 records", async ({ page }) => {
  await mockApi(page);
  const requests: string[] = [];
  await page.route("**/api/v1/sales?*", async route => {
    const url = new URL(route.request().url());
    const offset = Number(url.searchParams.get("offset") || 0);
    requests.push("offset=" + offset);
    const start = offset + 1;
    const end = Math.min(offset + 100, 150);
    const sales = Array.from({ length: Math.max(0, end - offset) }, (_, index) => ({
      id: start + index,
      order_id: "OMA-" + (start + index),
      sale_date: "2026-12-11",
      customer_name: "Customer " + (start + index),
      order_status: "Pending",
      total_amount: 1000,
      amount_paid: 0,
      product_balance: 1000,
    }));
    await route.fulfill({ json: sales });
  });
  await signIn(page);
  await page.getByRole("button", { name: /Sales/ }).first().click();
  await expect(page.getByText("Customer 100")).toBeVisible();
  await expect(page.getByText("Customer 101")).toHaveCount(0);
  await page.getByRole("button", { name: "Load more sales" }).click();
  await expect(page.getByText("Customer 101")).toBeVisible();
  await expect(page.getByText("Customer 150")).toBeVisible();
  expect(requests).toEqual(["offset=0", "offset=100"]);
  await expect(page.getByRole("button", { name: "Load more sales" })).toHaveCount(0);
});

test("sales search queries the complete server history, not only loaded pages", async ({ page }) => {
  await mockApi(page);
  const queries: string[] = [];
  await page.route("**/api/v1/sales?*", async route => {
    const url = new URL(route.request().url());
    const query = url.searchParams.get("q") || "";
    queries.push(query);
    if (query.toLowerCase() === "customer 149") {
      return route.fulfill({ json: [{
        id: 149, order_id: "OMA-149", sale_date: "2026-12-11",
        customer_name: "Customer 149", order_status: "Pending",
        total_amount: 1000, amount_paid: 0, product_balance: 1000,
      }] });
    }
    return route.fulfill({ json: Array.from({ length: 100 }, (_, index) => ({
      id: index + 1, order_id: "OMA-" + (index + 1),
      sale_date: "2026-12-11", customer_name: "Recent customer " + (index + 1),
      order_status: "Pending", total_amount: 1000, amount_paid: 0, product_balance: 1000,
    })) });
  });
  await signIn(page);
  await page.getByRole("button", { name: /Sales/ }).first().click();
  await page.getByPlaceholder("Search sales…").fill("Customer 149");
  await expect(page.getByText("Customer 149")).toBeVisible();
  await expect(page.getByText("Recent customer 1")).toHaveCount(0);
  await expect.poll(() => queries.includes("Customer 149")).toBe(true);
});

test("pending offline sale syncs automatically after the original staff account reconnects", async ({ page, context }) => {
  const requests: string[] = [];
  await mockApi(page, staff, requests);
  await signIn(page);
  await page.getByRole("button", { name: /Sales/ }).first().click();
  await page.getByPlaceholder("Customer name").fill("Reconnect Customer");
  await page.getByPlaceholder("Customer phone").fill("08000000002");
  await page.getByRole("combobox").nth(1).selectOption("1");
  await page.getByPlaceholder("Quantity").fill("1");
  await page.getByRole("button", { name: "Add item to sale" }).click();
  await page.route("**/api/v1/sales", route => route.request().method() === "POST" ? route.abort() : route.continue());
  await context.setOffline(true);
  await page.getByRole("button", { name: "Create sale" }).click();
  await expect(page.getByText("Unpaid sale saved on this device. It will sync when the connection returns.")).toBeVisible();
  await expect(page.getByText(/Offline sales awaiting sync/)).toBeVisible();
  const encryptedRows = await page.evaluate(async () => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const request = indexedDB.open("oma-sales-offline-v1", 3);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    try {
      const tx = db.transaction("sales", "readonly");
      const rows = await new Promise<unknown[]>((resolve, reject) => {
        const request = tx.objectStore("sales").getAll();
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      return JSON.stringify(rows);
    } finally {
      db.close();
    }
  });
  expect(encryptedRows).not.toContain("Reconnect Customer");
  expect(encryptedRows).not.toContain("08000000002");
  expect(encryptedRows).toContain('"encrypted":true');

  await page.unroute("**/api/v1/sales");
  await context.setOffline(false);
  await expect(page.getByText(/Offline sales awaiting sync/)).toHaveCount(0, { timeout: 20000 });
  await expect.poll(() => requests.includes("POST /sales"), { timeout: 20000 }).toBe(true);
});


test("legacy plaintext offline records are encrypted when the staff account opens the queue", async ({ page }) => {
  await mockApi(page);
  await page.goto("/webapp/");
  await page.evaluate(async () => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const request = indexedDB.open("oma-sales-offline-v1", 1);
      request.onupgradeneeded = () => request.result.createObjectStore("sales", { keyPath: "operationId" });
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    try {
      const tx = db.transaction("sales", "readwrite");
      tx.objectStore("sales").put({
        operationId: "legacy-plain-record-1",
        accountId: 7,
        payload: { operation_id: "legacy-plain-record-1", customer_name: "Legacy Plaintext Customer", customer_phone: "08012345678" },
        createdAt: "2026-12-11T10:00:00.000Z",
        state: "pending",
      });
      await new Promise<void>((resolve, reject) => {
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error);
      });
    } finally {
      db.close();
    }
  });

  await page.getByLabel("Username").fill("operator");
  await page.getByLabel("Password").fill("password123");
  await page.getByRole("button", { name: "Continue to workspace" }).click();
  await expect(page.getByText(/Offline sales awaiting sync/)).toBeVisible();
  await expect(page.getByText("Legacy Plaintext Customer")).toBeVisible();

  const stored = await page.evaluate(async () => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const request = indexedDB.open("oma-sales-offline-v1", 3);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    try {
      const tx = db.transaction("sales", "readonly");
      const rows = await new Promise<unknown[]>((resolve, reject) => {
        const request = tx.objectStore("sales").getAll();
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      return JSON.stringify(rows);
    } finally {
      db.close();
    }
  });
  expect(stored).not.toContain("Legacy Plaintext Customer");
  expect(stored).not.toContain("08012345678");
  expect(stored).toContain('"encrypted":true');
});


test("forbidden administrator API response is shown without clearing the authenticated session", async ({ page }) => {
  await mockApi(page, admin);
  await page.route("**/api/v1/users", route => route.fulfill({
    status: 403,
    contentType: "application/json",
    body: JSON.stringify({
      error: "Administrator access required.",
      users: [{ username: "private-account-marker" }],
    }),
  }));
  await signIn(page);
  await page.getByRole("button", { name: "Staff" }).click();
  await expect(page.getByText("Administrator access required.")).toBeVisible();
  await expect(page.getByText("private-account-marker")).toHaveCount(0);
  expect(await page.evaluate(() => sessionStorage.getItem("oma_web_session_token"))).toBe("test-token");
  await expect(page.getByRole("button", { name: "Sign out" })).toBeVisible();
});


test("freight-rate partial failure reports only the rate that was confirmed", async ({ page }) => {
  await mockApi(page, admin);
  const writes: Array<{ path: string; body: any }> = [];
  await page.route("**/api/v1/monthly-shipping-rates", async route => {
    if (route.request().method() === "GET") return route.fulfill({ json: [] });
    writes.push({ path: "/monthly-shipping-rates", body: route.request().postDataJSON() });
    return route.fulfill({ json: { id: 1, rate_per_cbm: 1200 } });
  });
  await page.route("**/api/v1/monthly-air-rates", async route => {
    if (route.request().method() === "GET") {
      return route.fulfill({ json: [
        { id: 1, rate_type: "normal", rate_per_kg: 300 },
        { id: 2, rate_type: "express", rate_per_kg: 500 },
      ] });
    }
    const body = route.request().postDataJSON();
    writes.push({ path: "/monthly-air-rates", body });
    return route.fulfill({
      status: 503,
      contentType: "application/json",
      body: JSON.stringify({ error: "Air rate service unavailable." }),
    });
  });

  await signIn(page);
  await page.getByRole("button", { name: "Shipping" }).click();
  await page.getByLabel("Sea freight per CBM (₦)").fill("1200");
  await page.getByLabel("Normal / Sensitive Air per KG (₦)").fill("300");
  await page.getByLabel("Express Air per KG (₦)").fill("500");
  await page.getByRole("button", { name: "Save this month's rates" }).click();

  await expect(page.getByText(/Partial update: Sea saved; remaining rates were not confirmed/)).toBeVisible();
  expect(writes.map(write => write.path)).toEqual(["/monthly-shipping-rates", "/monthly-air-rates"]);
  expect(writes[1].body.rate_type).toBe("normal");
});

test("shipment batch arrival and reversal use the protected server transitions", async ({ page }) => {
  await mockApi(page, admin);
  let batchStatus = "In Transit";
  const transitions: string[] = [];
  await page.route("**/api/v1/batches**", async route => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.pathname === "/api/v1/batches" && request.method() === "GET") {
      return route.fulfill({ json: [{
        id: 1, name: "December sea batch", transport_mode: "sea",
        status: batchStatus, sale_ids: [101], departed_at: "2026-12-01T00:00:00",
        arrived_at: batchStatus === "Arrived" ? "2026-12-12T00:00:00" : null,
      }] });
    }
    if (url.pathname === "/api/v1/batches/1/arrive" && request.method() === "POST") {
      transitions.push("arrive");
      batchStatus = "Arrived";
      return route.fulfill({ json: { ok: true, status: batchStatus } });
    }
    if (url.pathname === "/api/v1/batches/1/undo-arrival" && request.method() === "POST") {
      transitions.push("undo-arrival");
      batchStatus = "In Transit";
      return route.fulfill({ json: { ok: true, status: batchStatus } });
    }
    return route.fulfill({ json: [] });
  });

  await signIn(page);
  await page.getByRole("button", { name: "Shipment batches" }).click();
  await expect(page.getByText("December sea batch")).toBeVisible();
  await page.getByRole("button", { name: "Mark arrived" }).click();
  await expect(page.getByRole("cell", { name: "Arrived" })).toBeVisible();
  await page.getByRole("button", { name: "Undo arrival" }).click();
  await expect(page.getByRole("cell", { name: "In Transit" })).toBeVisible();
  expect(transitions).toEqual(["arrive", "undo-arrival"]);
});


test("payment ledger records only verified transfers and preserves a reasoned void", async ({ page }) => {
  await mockApi(page, admin);
  let ledger: any = {
    minimum_first_payment: 1000,
    amount_paid: 0,
    outstanding: 3000,
    payments: [],
  };
  const writes: Array<{ path: string; body: any }> = [];
  await page.route("**/api/v1/sales**", async route => {
    const request = route.request();
    const path = new URL(request.url()).pathname.replace("/api/v1", "");
    if (path === "/sales" && request.method() === "GET") {
      return route.fulfill({ json: [{
        id: 1, order_id: "OMB-101", customer_name: "Payment parity customer",
        product_balance: 3000, sale_type: "preorder",
      }] });
    }
    if (path === "/sales/1/payments" && request.method() === "GET") {
      return route.fulfill({ json: ledger });
    }
    if (path === "/sales/1/payments" && request.method() === "POST") {
      const body = request.postDataJSON();
      writes.push({ path, body });
      ledger = {
        minimum_first_payment: 1000,
        amount_paid: 1000,
        outstanding: 2000,
        payments: [{
          id: 99, amount: body.amount,
          transaction_reference: body.transaction_reference,
          received_at: "2026-12-12T10:00:00",
          verified_at: "2026-12-12T10:01:00",
          voided_at: null,
        }],
      };
      return route.fulfill({ json: { ok: true } });
    }
    if (path === "/sales/1/payments/99/void" && request.method() === "POST") {
      const body = request.postDataJSON();
      writes.push({ path, body });
      ledger = {
        ...ledger,
        amount_paid: 0,
        outstanding: 3000,
        payments: [{ ...ledger.payments[0], voided_at: "2026-12-12T10:05:00", void_reason: body.reason }],
      };
      return route.fulfill({ json: { ok: true } });
    }
    return route.fallback();
  });

  await signIn(page);
  await page.getByRole("button", { name: "Payments" }).click();
  await page.getByRole("button", { name: /OMB-101/ }).click();
  await expect(page.getByText(/Minimum first payment/)).toBeVisible();
  const recordPayment = page.getByRole("button", { name: "Record payment" });
  await expect(recordPayment).toBeDisabled();
  await page.getByPlaceholder("Amount").fill("1000");
  await page.getByPlaceholder("Bank transaction reference").fill("BANK-REF-101");
  await page.getByLabel("I have checked and verified this transfer.").check();
  await expect(recordPayment).toBeEnabled();
  await recordPayment.click();
  await expect(page.getByText("Verified", { exact: true })).toBeVisible();

  page.on("dialog", dialog => dialog.accept("Duplicate bank transfer reference; correcting ledger."));
  await page.getByRole("button", { name: "Void" }).click();
  await expect(page.getByText("Voided", { exact: true })).toBeVisible();
  expect(writes).toHaveLength(2);
  expect(writes[0].body).toMatchObject({
    amount: 1000,
    transaction_reference: "BANK-REF-101",
    verification_confirmed: true,
  });
  expect(writes[1].body.reason).toBe("Duplicate bank transfer reference; correcting ledger.");
});

test("delivery completion requires recipient and proof before sending the status change", async ({ page }) => {
  await mockApi(page, staff);
  const updates: any[] = [];
  await page.route("**/api/v1/deliveries**", async route => {
    const request = route.request();
    const path = new URL(request.url()).pathname.replace("/api/v1", "");
    if (path === "/deliveries" && request.method() === "GET") {
      return route.fulfill({ json: [{
        id: 55, method: "Courier", status: "Out for Delivery",
        delivery_address: "12 Test Street", courier_name: "Oma Dispatch",
        sale_ids: [101], status_history: [],
      }] });
    }
    if (path === "/deliveries/ready" && request.method() === "GET") return route.fulfill({ json: [] });
    if (path === "/deliveries/suggestions" && request.method() === "GET") return route.fulfill({ json: [] });
    if (path === "/deliveries/55/status" && request.method() === "POST") {
      updates.push(request.postDataJSON());
      return route.fulfill({ json: { ok: true } });
    }
    return route.fallback();
  });

  await signIn(page);
  await page.getByRole("button", { name: "Deliveries" }).click();
  await page.getByLabel("Delivery status for 55").selectOption("Delivered");
  await page.getByRole("button", { name: "Save" }).click();
  expect(updates).toHaveLength(0);

  await page.getByPlaceholder("Recipient name").fill("Ada Okafor");
  await page.getByPlaceholder("Proof reference").fill("POD-OMA-101");
  await page.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => updates.length).toBe(1);
  expect(updates[0]).toMatchObject({
    status: "Delivered",
    recipient_name: "Ada Okafor",
    proof_reference: "POD-OMA-101",
  });
});
