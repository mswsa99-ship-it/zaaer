import type { Page } from "@playwright/test";

/**
 * A finished stage group of the reservation page folds (its content is hidden, nothing removed).
 * A test that reads content inside such a group opens it first, like a person would: the assertions stay as they were.
 * key: "identity" | "payment" | "stay" (the data-testid res-group-<key> of the group); label: the heading of that group.
 */
export async function openStage(page: Page, key: "identity" | "payment" | "stay", label: string): Promise<void> {
  const group = page.getByTestId(`res-group-${key}`);
  if (await group.isVisible().catch(() => false)) return;
  const toggle = page.getByRole("button", { name: new RegExp(`^${label}.*فتح$`) });
  if (await toggle.count()) await toggle.first().click();
}
