import { t, textOr, usesWords } from "@/core/i18n";
import { SETTINGS_SCREENS } from "@/core/nav/settings-screens";

usesWords("access.permissions", "aiAssistant.permissions", "insights.permissions");
usesWords("leads.permissions");

/**
 * A permission's label: from access.json, or from the owning module's own language file
 * (`<module>.permissions.<rest of key>`), so a module adding permissions keeps its labels with it.
 */
export function permissionLabel(key: string): string {
  // A Settings screen's own key (standard 6.1 §8.5): "<screen name>: <View | Create / Edit | Delete>".
  const m = /^settings\.([a-z_]+)\.(view|manage|delete)$/.exec(key);
  const screen = m ? SETTINGS_SCREENS.find((s) => s.prefix === m[1]) : undefined;
  if (m && screen) {
    return t("access.roleGrid.settings.keyLabel", {
      screen: t(`settings.screens6.names.${screen.navId}`),
      action: t(`access.roleGrid.settings.columns.${m[2]}`),
    });
  }
  const [module = "", ...rest] = key.split(".");
  // A module key with an underscore (ai_assistant) keeps its words in its camelCase file.
  const file = module.replace(/_([a-z])/g, (_m, c: string) => c.toUpperCase());
  return textOr(`access.permissions.${key}`, textOr(`${file}.permissions.${rest.join(".")}`, key));
}
