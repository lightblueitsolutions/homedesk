import { en } from "@/locales/en/index.generated";
import { currentWords, wordVars } from "./words";

export { NEUTRAL_WORDS, parseWords, wordVars, withWords, type CompanyWords } from "./words";

type Vars = Record<string, string | number>;

/** Look up a language key such as `shell.nav.home`. English only for now. */
export function t(key: string, vars?: Vars): string {
  const [file, ...path] = key.split(".");
  let node: unknown = file ? (en as Record<string, unknown>)[file] : undefined;
  for (const part of path) {
    if (node && typeof node === "object") node = (node as Record<string, unknown>)[part];
    else node = undefined;
  }
  // A section may hold keys that contain dots themselves (access.permissions."jobs.cancel").
  if (typeof node !== "string" && file && path.length > 2) {
    const section = (en as Record<string, Record<string, unknown> | undefined>)[file]?.[path[0]!];
    if (section && typeof section === "object")
      node = (section as Record<string, unknown>)[path.slice(1).join(".")];
  }
  if (typeof node !== "string") {
    if (process.env.NODE_ENV !== "production") console.warn(`Missing language key: ${key}`);
    return key;
  }
  // The company's words ({Loc}, {locs}, {LocHead}...) fill themselves unless the caller gave them.
  const all =
    /\{(?:Loc|loc|Locs|locs|LocHead|locHead|ALoc|aLoc)\}/.test(node) && !(vars && "Loc" in vars)
      ? { ...wordVars(currentWords()), ...vars }
      : vars;
  return all ? node.replace(/\{(\w+)\}/g, (_, k: string) => String(all[k] ?? `{${k}}`)) : node;
}
