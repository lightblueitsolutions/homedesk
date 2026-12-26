import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

/**
 * DL-5936: a button that removes, cancels or pays with no question in between is marked with
 * actsAtOnce, so a press made before the page is ready is never kept and given later. Each one is
 * named here by the words it shows. A new button of this kind asks a question first, or joins the
 * list.
 */
const AT_ONCE: [file: string, words: string][] = [
  ["branch-hours/ui/BranchHoursPanel.tsx", '{t("branchHours.holidays.remove")}'],
  ["field-extras/ui/StaffPhotoPanel.tsx", '{t("fieldExtras.photo.remove")}'],
  ["staff-documents/ui/StaffDocuments.tsx", '{t("staffDocuments.actions.clear")}'],
  ["locate/components/JobLocationPanel.tsx", '{t("locate.job.stop")}'],
  ["platform/ui/PlatformUsersScreen.tsx", "{t(`platform.users.makeRole.${otherRole}`)}"],
  ["platform/ui/PlatformUsersScreen.tsx", '{t("platform.users.newLink")}'],
  ["platform/ui/PlatformUsersScreen.tsx", '{t("platform.users.switchOff")}'],
  ["platform/ui/PlatformUsersScreen.tsx", '{t("platform.users.switchOn")}'],
  ["locate/components/LinkSender.tsx", '{t("locate.send.whatsapp")}'],
  ["locate/components/LinkSender.tsx", '{t("locate.send.copy")}'],
  ["loyalty/ui/PointsJobCard.tsx", '{t("loyalty.job.send")}'],
  ["field/components/DispatchPanel.tsx", '{t("field.dispatch.sendLink")}'],
  ["field/components/FieldJobView.tsx", '{t("field.job.sendLink")}'],
  ["sms-options/ui/LinkSmsButton.tsx", '{busy ? t("smsOptions.link.sending")'],
  ["access/ui/OwnerHandoverPanel.tsx", '{t("access.handover.cancelHandover")}'],
  ["access/ui/OwnerHandoverPanel.tsx", '{t("access.handover.decline")}'],
  ["access/ui/StaffAccessActions.tsx", "{labels[a]}"],
  ["booking/components/JobSlotPanel.tsx", '{t("booking.job.release")}'],
  ["memberships/ui/VisitJobCard.tsx", '{t("memberships.job.use")}'],
  ["delivery-offers/ui/JobOffersCard.tsx", '{t("deliveryOffers.job.approve")}'],
  ["money/components/ReceiveCashScreen.tsx", '{t("money.receive.cancel")}'],
  ["messaging/components/NotificationRules.tsx", '{t("messaging.rules.reset")}'],
  ["ai-assistant/components/AiForms.tsx", "{label}\n      </ActionButton>"],
  ["ai-assistant/components/ConnectPanel.tsx", "{label}"],
  ["ai-assistant/components/ConnectPanel.tsx", '{t("aiAssistant.connect.allow")}'],
];

/** The same for a switch that ends access or sign-in protection, or puts money on an order. */
const SWITCHES: [file: string, words: string][] = [
  ["ai-assistant/components/AiForms.tsx", "label={label}\n        hint={hint}\n        onChange"],
  ["access/ui/TwoFactorPanels.tsx", 'label={t("access.twoFactor.myToggle")}'],
  ["access/ui/TwoFactorPanels.tsx", 'label={t("access.twoFactor.staffToggle")}'],
  ["access/ui/TwoFactorPanels.tsx", 'label={t("access.twoFactor.lockToggle")}'],
  ["access/ui/SignInExtras.tsx", 'label={t("access.signInRules.mobileToggle")}'],
  ["delivery-offers/ui/JobOffersCard.tsx", 'label={t("deliveryOffers.job.urgent")}'],
  ["vouchers/ui/Vip.tsx", 'label={t("vouchers.vip.toggle")}'],
];

describe("a button that acts with no question", () => {
  it.each(AT_ONCE)("%s %s is marked", (file, words) => {
    const parts = readFileSync(`src/modules/${file}`, "utf8").split(words);
    expect(parts.length).toBeGreaterThan(1);
    for (const before of parts.slice(0, -1)) {
      const button = before.slice(
        before.search(/<(Action)?[Bb]utton\b(?![\s\S]*<(Action)?[Bb]utton\b)/),
      );
      expect(button).toMatch(/\b(actsAtOnce|data-acts-at-once)\b/);
    }
  });

  it.each(SWITCHES)("%s %s is marked", (file, words) => {
    const text = readFileSync(`src/modules/${file}`, "utf8");
    const at = text.indexOf(words);
    expect(at).toBeGreaterThan(0);
    const from = text.lastIndexOf("<Toggle", at);
    expect(text.slice(from, text.indexOf("/>", at))).toMatch(/\bactsAtOnce\b/);
  });

  it("the form that spends points is marked", () => {
    expect(readFileSync("src/modules/loyalty/ui/PointsJobCard.tsx", "utf8")).toMatch(
      /<form\s+data-acts-at-once=""[^>]*aria-label=\{t\("loyalty\.job\.use"\)\}/,
    );
  });
});
