import { t } from "@/core/i18n";
import { SETTINGS_SCREENS } from "@/core/nav/settings-screens";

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
  const own = `access.permissions.${key}`;
  const fromAccess = t(own);
  if (fromAccess !== own) return fromAccess;
  const [module = "", ...rest] = key.split(".");
  // A module key with an underscore (ai_assistant) keeps its words in its camelCase file.
  const file = module.replace(/_([a-z])/g, (_m, c: string) => c.toUpperCase());
  const theirs = `${file}.permissions.${rest.join(".")}`;
  const fromModule = t(theirs);
  return fromModule !== theirs ? fromModule : key;
}
