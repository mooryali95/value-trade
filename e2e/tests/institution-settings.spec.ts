// Institution settings tab of /admin/ops (?tab=institution).
import { test, expect, open, signIn, confirmDialog } from "./support/fixtures";
import { createUser, uniqueTag, SEEDED, SEED_PASSWORD } from "./support/db";
import { t } from "./support/i18n";

test.describe("institution settings", () => {
  test("a user without an admin role sees the access note and no form", async ({ page }) => {
    const tag = uniqueTag();
    const email = `noinst.${tag}@e2e.local`;
    const password = `Noinst-${tag}1`;
    await createUser({ email, password, fullName: `مستخدم ${tag}` });

    await signIn(page, email, password);
    await open(page, "/admin/ops?tab=institution");

    await expect(page.getByRole("heading", { name: t("inst_title") }).first()).toBeVisible();
    await expect(page.getByText(t("inst_accessDenied"))).toBeVisible();
    await expect(page.getByRole("button", { name: t("inst_save") })).toHaveCount(0);
  });

  test("leaving mandatory asks for confirmation, and cancelling keeps the settings", async ({ page }) => {
    await signIn(page, SEEDED.admin.email, SEED_PASSWORD);
    await open(page, "/admin/ops?tab=institution");

    await expect(page.getByRole("heading", { name: t("inst_title") }).first()).toBeVisible();
    await expect(page.getByRole("navigation", { name: t("ops_tabsLabel") })).toBeVisible();

    // Before the migrations are applied the panel is read-only with a notice.
    const pending = page.getByText(t("inst_pendingDbTitle"));
    const mandatory = page.getByRole("radio", { name: new RegExp(t("inst_modeMandatory")) }).first();
    await expect(pending.or(mandatory)).toBeVisible();
    if (await pending.isVisible()) {
      // No form may be editable: either no save button is rendered (read path
      // pending) or every save button is disabled (write path pending).
      await expect(pending).toBeVisible();
      await expect(page.getByText(t("inst_emptyDesc"))).toHaveCount(0);
      const saves = page.getByRole("button", { name: t("inst_save") });
      for (const save of await saves.all()) await expect(save).toBeDisabled();
      return;
    }

    await expect(mandatory).toBeChecked();
    await page.getByRole("radio", { name: new RegExp(t("inst_modeOptional")) }).first().check();
    await page.getByRole("button", { name: t("inst_save") }).first().click();

    const dialog = confirmDialog(page);
    await expect(dialog).toBeVisible();
    await expect(dialog.getByText(t("inst_leaveMandatoryTitle"))).toBeVisible();
    await dialog.getByRole("button", { name: t("cancel") }).click();
    await expect(dialog).toHaveCount(0);

    await page.reload();
    await expect(page.getByRole("radio", { name: new RegExp(t("inst_modeMandatory")) }).first()).toBeChecked();
  });
});
