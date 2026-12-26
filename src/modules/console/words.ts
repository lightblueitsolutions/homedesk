import "server-only";
import { translate } from "@/core/i18n";
import { en } from "@/locales/en/index.generated";
import console from "@/locales/en/console.json";

// The console's words, for the server alone. The shared list (`en`) goes to every visitor's browser,
// so the console's file is left out of it (scripts/generate-indexes.mjs) and added only here.

const texts = { ...en, console };

export const words = console;
export const t = (key: string, vars?: Record<string, string | number>): string =>
  translate(texts, key, vars);
