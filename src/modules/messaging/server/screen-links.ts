import "server-only";
import { t } from "@/core/i18n";
import type { ScreenLink } from "../components/NotificationRules";

/** Where customer messages are set today (DL-3524), with their §8 names. */
export function notificationScreenLinks(): ScreenLink[] {
  return [
    {
      navId: "settings-sms",
      href: "/settings/sms",
      name: t("settings.screens6.names.settings-sms"),
    },
    {
      navId: "messaging-settings",
      href: "/settings/messages",
      name: t("settings.screens6.names.messaging-settings"),
    },
  ];
}
