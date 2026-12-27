import { en } from "@/locales/en/index.generated";
import { currentWords, wordVars } from "./words";

export {
  NEUTRAL_WORDS,
  currentWords,
  parseWords,
  wordVars,
  withWords,
  type CompanyWords,
} from "./words";

type Vars = Record<string, string | number>;

/** `{number|form for one|form for many}`; a form may hold plain placeholders such as {loc}. */
const COUNT_FORMS = /\{(\w+)\|((?:[^|{}]|\{\w+\})*)\|((?:[^|{}]|\{\w+\})*)\}/g;

/**
 * The one way a text agrees with its count (DL-5406): `{count} {count|person|people}` reads
 * "1 person" and "2 people". The first word is for exactly one, the second for every other number.
 */
function withCounts(text: string, vars: Vars): string {
  return text.replace(COUNT_FORMS, (whole, k: string, one, many) =>
    vars[k] === undefined ? whole : String(vars[k]) === "1" ? one : many,
  );
}

/** Look up a language key such as `shell.nav.home`. English only for now. */
export const t = (key: string, vars?: Vars): string => translate(en, key, vars);

/** The same, in a list of texts of its own (the admin console's words never reach a browser file). */
export function translate(texts: Record<string, unknown>, key: string, vars?: Vars): string {
  const [file, ...path] = key.split(".");
  let node: unknown = file ? texts[file] : undefined;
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
  // Two answers every module can get without knowing them (DL-6225): nothing came back, and a link or
  // code that is shown once was made already by the press whose answer was lost.
  if (typeof node !== "string" && path.at(-1) === "no_connection")
    node = en.core.errors.noConnection;
  if (typeof node !== "string" && path.at(-1) === "request_key_used")
    node = en.core.errors.madeAlready;
  if (typeof node !== "string") {
    if (process.env.NODE_ENV !== "production") console.warn(`Missing language key: ${key}`);
    return key;
  }
  // The company's words ({Loc}, {locs}, {LocHead}...) fill themselves unless the caller gave them.
  const all =
    /\{(?:Loc|loc|Locs|locs|LocHead|locHead|ALoc|aLoc)\}/.test(node) && !(vars && "Loc" in vars)
      ? { ...wordVars(currentWords()), ...vars }
      : vars;
  return all
    ? withCounts(node, all).replace(/\{(\w+)\}/g, (_, k: string) => String(all[k] ?? `{${k}}`))
    : node;
}
