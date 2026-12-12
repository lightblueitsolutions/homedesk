import { t } from "@/core/i18n";
import { currentWords, wordVars } from "@/core/i18n/words";
import { en } from "@/locales/en/index.generated";

const flat = (en as unknown as { access?: { permissions?: Record<string, unknown> } }).access
  ?.permissions;

/**
 * A permission's label: from access.json's `permissions` (its keys are whole permission keys, dots
 * included, so they are read directly: t() splits on dots and never found them), or from the owning
 * module's own language file (`<module>.permissions.<rest of key>`). Falls back to the key itself.
 */
export function permissionLabel(key: string): string {
  const own = flat?.[key];
  if (typeof own === "string" && own.trim() !== "") {
    const vars = wordVars(currentWords());
    return own.replace(/\{(\w+)\}/g, (m, k: string) => vars[k] ?? m);
  }
  const [module, ...rest] = key.split(".");
  const theirs = `${module}.permissions.${rest.join(".")}`;
  const fromModule = t(theirs);
  return fromModule !== theirs ? fromModule : key;
}
