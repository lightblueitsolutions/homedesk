import { readdirSync, readFileSync, statSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { describe, expect, it, vi } from "vitest";
import { PERMISSIONS, SETTINGS_PERMISSIONS } from "@/core/permissions/catalogue";

type Words = { [key: string]: string | Words };
type Loader = ((this: object, code: string) => string) & {
  wordsIn(code: string, texts: Words): Words;
  readTexts(): Words;
};
const pageWords = createRequire(import.meta.url)("./page-words.cjs") as Loader;
const texts = pageWords.readTexts();
const { wordsIn } = pageWords;

const SMALL: Words = {
  jobs: { card: { title: "Order", open: "Open" }, status: { done: "Done" }, statusNow: "Now" },
  access: { permissions: { "jobs.cancel": "Cancel orders", "jobs.view": "See orders" } },
  core: { save: "Save" },
};

/** A call for a made-up key. Not written out as one: check:language would look the key up. */
const call = (key: string) => `t("${key}")`;
const MADE_UP = "jobs.card.title";

describe("the words a browser file gets (DL-5750)", () => {
  it("a key brings its own text and nothing else", () => {
    expect(wordsIn(call(MADE_UP), SMALL)).toEqual({ jobs: { card: { title: "Order" } } });
  });
  it("the start of a key brings every text under it", () => {
    expect(wordsIn("t(`jobs.status.${s}`)", SMALL)).toEqual({ jobs: { status: { done: "Done" } } });
    expect(wordsIn('const at = "jobs.card"; t(`${at}.open`)', SMALL)).toEqual({
      jobs: { card: SMALL.jobs && (SMALL.jobs as Words).card },
    });
    expect(wordsIn("t(`jobs.st${s}`)", SMALL)).toEqual({
      jobs: { status: { done: "Done" }, statusNow: "Now" },
    });
    expect(wordsIn('"jobs.card." + x', SMALL)).toEqual({
      jobs: { card: { title: "Order", open: "Open" } },
    });
  });
  it("a key with a dot in its last name is found, whole or begun", () => {
    const cancel = { access: { permissions: { "jobs.cancel": "Cancel orders" } } };
    expect(wordsIn(call("access.permissions.jobs.cancel"), SMALL)).toEqual(cancel);
    expect(wordsIn("t(`access.permissions.jobs.c${rest}`)", SMALL)).toEqual(cancel);
  });
  it("a file's name alone is an ordinary word, also with a dot behind it", () => {
    expect(wordsIn('may(`jobs.${action}`); key.startsWith("core.")', SMALL)).toEqual({});
    expect(wordsIn('const area = "jobs"; open("core")', SMALL)).toEqual({});
  });
  it("a direct look into the list brings what is looked at", () => {
    const use = 'import { en } from "@/locales/en/index.generated"; const x = en.jobs.status;';
    expect(wordsIn(use, SMALL)).toEqual({ jobs: { status: { done: "Done" } } });
    expect(wordsIn("when.jobs.status", SMALL)).toEqual({});
  });

  it("goes behind the directive, on the same line, and keeps the rest as it is", () => {
    const code = '// What it is\n"use client";\n\nimport x from "y";\nt("core.toggle.on");\n';
    const run = (resourcePath: string, given: string) =>
      pageWords.call({ resourcePath, addDependency: () => undefined }, given);
    const out = run("/any/file.tsx", code);
    expect(out.split("\n")).toHaveLength(code.split("\n").length);
    expect(out.indexOf('"use client";')).toBeLessThan(out.indexOf("__addWords"));
    expect(out).toContain('import x from "y";\nt("core.toggle.on");\n');
    expect(run("/any/file.tsx", "export const a = 1;")).toBe("export const a = 1;");
  });
  it("the browser's own list starts with the two answers any module may get", () => {
    const list = path.resolve(__dirname, "../../locales/en/index.generated.ts");
    const out = pageWords.call({ resourcePath: list, addDependency: () => undefined }, "");
    expect(JSON.parse(out.replace(/^export const en = |;$/g, ""))).toEqual({
      core: { errors: { noConnection: expect.any(String), madeAlready: expect.any(String) } },
    });
  });
  it("holds no word of the admin console", () => {
    expect(Object.keys(texts)).not.toContain("console");
  });
});

const src = path.resolve(__dirname, "../..");
const files = (function walk(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const full = path.join(dir, name);
    if (statSync(full).isDirectory()) return walk(full);
    return /\.tsx?$/.test(name) && !/\.(test|generated)\./.test(name) ? [full] : [];
  });
})(src);
const lookUp = (words: Words, key: string) =>
  key.split(".").reduce<unknown>((n, k) => (n as Words | undefined)?.[k], words);

describe("every file of the product", () => {
  it("gets each text it names", () => {
    let keys = 0;
    for (const file of files) {
      const code = readFileSync(file, "utf8");
      const words = wordsIn(code, texts);
      for (const [, key] of code.matchAll(/\bt\(\s*"([^"]+)"/g)) {
        keys += 1;
        expect(lookUp(words, key!), `${file}: ${key}`).toBe(lookUp(texts, key!));
      }
    }
    expect(keys).toBeGreaterThan(4000);
  });

  it("a key that begins with no more than its file's name has its section named", () => {
    for (const file of files) {
      const code = readFileSync(file, "utf8");
      if (/^"use client"/m.test(code) && /\b(?:t|textOr)\(\s*`[a-z]\w*\.\$\{/.test(code))
        expect(code, file).toContain("usesWords(");
    }
  });

  it("a page of the server hands over a text, never the key of one", () => {
    const handed: string[] = [];
    for (const file of files.filter((f) => f.startsWith(path.join(src, "app")))) {
      const code = readFileSync(file, "utf8");
      if (/^"use client"/m.test(code)) continue;
      // Every value given to a component, without what t() has already turned into text.
      for (const [value] of code.matchAll(/\s\w+=(?:"[^"]*"|\{[^{}]*\})/g))
        for (const [, key] of value.replace(/\bt\([^)]*\)/g, "").matchAll(/"([a-z][\w.]*)"/g))
          if (typeof lookUp(texts, key!) === "string") handed.push(`${file}: ${key}`);
    }
    expect(handed).toEqual([]);
  });

  it("the Settings menu gets the name of every screen, which the server picks (DL-6240)", () => {
    const words = wordsIn(
      readFileSync(path.join(src, "modules/settings/components/SettingsMenu.tsx"), "utf8"),
      texts,
    );
    const names = "settings.screens6.names";
    expect(lookUp(words, names)).toBeDefined();
    expect(lookUp(words, names)).toEqual(lookUp(texts, names));
  });

  it("the role screen gets the name of every permission", async () => {
    const own = ["permission-label.ts", "ui/admin/RoleGrid.tsx"].map((f) =>
      readFileSync(path.join(src, "modules/access", f), "utf8"),
    );
    const words = wordsIn(own.join("\n"), texts);
    vi.resetModules();
    vi.doMock("@/locales/en/index.generated", () => ({ en: words }));
    const { permissionLabel } = await import("@/modules/access/permission-label");
    for (const { key } of [...PERMISSIONS, ...SETTINGS_PERMISSIONS])
      expect(permissionLabel(key), key).not.toMatch(/^[a-z_]+\.[a-z_.]+$/);
    vi.doUnmock("@/locales/en/index.generated");
  });
});

describe("a text that is missing all the same", () => {
  it("the page gets the whole list, once, and says so", async () => {
    vi.resetModules();
    vi.stubEnv("NODE_ENV", "production");
    const said = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const all = vi.fn(() => ({ all: { jobs: { card: { title: "Order" } } } }));
    vi.doMock("@/locales/en/index.generated", () => ({ en: { core: { errors: {} } } }));
    vi.doMock("./all-words", all);
    const { t, textOr } = await import("./index");
    const { ALL_WORDS_EVENT } = await import("./add-words");
    const drawn = new Promise((done) => window.addEventListener(ALL_WORDS_EVENT, done));
    expect(textOr(MADE_UP, "none")).toBe("none");
    expect(said).not.toHaveBeenCalled();
    expect(t(MADE_UP)).toBe(MADE_UP);
    expect(t(MADE_UP)).toBe(MADE_UP);
    expect(said).toHaveBeenCalledWith("Missing language key: jobs.card.title");
    await drawn;
    expect(t(MADE_UP)).toBe("Order");
    expect(all).toHaveBeenCalledTimes(1);
    vi.unstubAllEnvs();
    vi.doUnmock("@/locales/en/index.generated");
    vi.doUnmock("./all-words");
    said.mockRestore();
  });

  it("a text that is in no list does not draw the page again: that would lose what the person chose", async () => {
    vi.resetModules();
    vi.stubEnv("NODE_ENV", "production");
    const said = vi.spyOn(console, "error").mockImplementation(() => undefined);
    vi.doMock("@/locales/en/index.generated", () => ({ en: { core: { errors: {} } } }));
    vi.doMock("./all-words", () => ({ all: { jobs: { card: { title: "Order" } } } }));
    const { t, textOr } = await import("./index");
    const { ALL_WORDS_EVENT } = await import("./add-words");
    const drawn = vi.fn();
    window.addEventListener(ALL_WORDS_EVENT, drawn);
    const nowhere = ["jobs", "card", "nowhere"].join(".");
    expect(t(nowhere)).toBe(nowhere);
    await vi.waitFor(() => expect(textOr(MADE_UP, "")).toBe("Order"));
    await new Promise((done) => setTimeout(done, 20));
    expect(drawn).not.toHaveBeenCalled();
    window.removeEventListener(ALL_WORDS_EVENT, drawn);
    vi.unstubAllEnvs();
    vi.doUnmock("@/locales/en/index.generated");
    vi.doUnmock("./all-words");
    said.mockRestore();
  });
});
