import { SETTINGS_LEGACY } from "./catalogue";

/** Who is asking: the Owner flag and the role's keys (the signed-in person's access). */
export interface SettingsHolder {
  isOwner: boolean;
  permissions: Record<string, string>;
}

export type SettingsAction = "view" | "manage" | "delete";

/**
 * May this person use a Settings screen (standard 6.1 §8.5)? The same answer as the database's
 * app.may_setting: the Owner; the screen's own key (Create/Edit or Delete also give View); or,
 * unless `legacy` is false, the key that already gave the screen. Showing is not permission: the
 * database checks every read and save again.
 */
export function maySetting(
  who: SettingsHolder,
  screen: string,
  action: SettingsAction = "view",
  legacy = true,
): boolean {
  if (who.isOwner) return true;
  const own = (a: SettingsAction) => `settings.${screen}.${a}` in who.permissions;
  if (own(action)) return true;
  if (action === "view" && (own("manage") || own("delete"))) return true;
  const old = SETTINGS_LEGACY[screen];
  return legacy && Boolean(old) && old! in who.permissions;
}
