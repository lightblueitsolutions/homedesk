import { en } from "@/locales/en/index.generated";

type Vars = Record<string, string | number>;

/** Look up a language key such as `shell.nav.home`. English only for now. */
export function t(key: string, vars?: Vars): string {
  const [file, ...path] = key.split(".");
  let node: unknown = file ? (en as Record<string, unknown>)[file] : undefined;
  for (const part of path) {
    if (node && typeof node === "object") node = (node as Record<string, unknown>)[part];
    else node = undefined;
  }
  if (typeof node !== "string") {
    if (process.env.NODE_ENV !== "production") console.warn(`Missing language key: ${key}`);
    return key;
  }
  return vars ? node.replace(/\{(\w+)\}/g, (_, k: string) => String(vars[k] ?? `{${k}}`)) : node;
}
