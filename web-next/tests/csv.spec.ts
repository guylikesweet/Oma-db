import { expect, test } from "@playwright/test";
import { csvCell } from "../lib/csv";

test("CSV export escapes formula-like text values", () => {
  expect(csvCell("=HYPERLINK(\"https://example.invalid\")")).toBe("\"'=HYPERLINK(\"\"https://example.invalid\"\")\"");
  expect(csvCell("  @SUM(1,2)")).toBe("\"'  @SUM(1,2)\"");
});

test("CSV export preserves ordinary negative numeric values", () => {
  expect(csvCell(-1250)).toBe("\"-1250\"");
  expect(csvCell("0")).toBe("\"0\"");
});
