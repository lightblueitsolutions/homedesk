// The page the phone shows without a connection is there at every moment, also while a newer copy
// of it is being kept (public/sw.js).
import { readFileSync } from "node:fs";
import vm from "node:vm";
import { describe, expect, it } from "vitest";

const SHELL = "homedesk-offline-shell";

/** The page script with a store of its own; `onStep` runs before every change of the store. */
function phone(site: Record<string, string>, onStep: (stores: Stores) => void = () => {}) {
  const stores: Stores = new Map();
  const step = async () => onStep(stores);
  const pathOf = (k: unknown) => (typeof k === "string" ? k : (k as { url: string }).url);
  const open = async (name: string) => {
    if (!stores.has(name)) {
      await step();
      stores.set(name, new Map());
    }
    const store = stores.get(name)!;
    return {
      put: async (k: unknown, r: { text: () => Promise<string> }) => {
        await step();
        store.set(pathOf(k), await r.text());
      },
      delete: async (k: unknown) => {
        await step();
        return store.delete(pathOf(k));
      },
      keys: async () => [...store.keys()].map((url) => ({ url })),
    };
  };
  const answer = (body: string | undefined) => ({
    ok: body !== undefined,
    text: async () => body ?? "",
    clone: () => answer(body),
  });
  const listeners = new Map<string, (e: unknown) => void>();
  const self = {
    addEventListener: (type: string, f: (e: unknown) => void) => listeners.set(type, f),
    location: { origin: "https://phone.example" },
  };
  vm.runInNewContext(readFileSync("public/sw.js", "utf8"), {
    self,
    URL,
    fetch: async (path: string) => answer(site[path]),
    caches: {
      open,
      has: async (name: string) => stores.has(name),
      delete: async (name: string) => {
        await step();
        return stores.delete(name);
      },
    },
  });
  const keep = async () => {
    let work: Promise<unknown> = Promise.resolve();
    listeners.get("message")!({
      origin: self.location.origin,
      data: { type: "homedesk-offline-warm" },
      waitUntil: (p: Promise<unknown>) => (work = p),
    });
    await work;
  };
  return { stores, keep };
}
type Stores = Map<string, Map<string, string>>;

const page = (n: number) => `<script src="/_next/static/chunks/app-${n}.js"></script>`;

describe("the page a phone keeps for use without a connection", () => {
  it("is there with its files at every step while a newer copy is kept, and the old files go", async () => {
    const site: Record<string, string> = {
      "/offline": page(1),
      "/_next/static/chunks/app-1.js": "one",
    };
    const gaps: string[] = [];
    let watching = false;
    const { stores, keep } = phone(site, (now) => {
      if (!watching) return;
      const kept = now.get(SHELL);
      const html = kept?.get("/offline");
      const file = html?.match(/\/_next[^"]+/)?.[0];
      if (!html || !file || !kept?.has(file)) gaps.push(html ?? "no page");
    });
    await keep();
    expect([...stores.get(SHELL)!.keys()].sort()).toEqual([
      "/_next/static/chunks/app-1.js",
      "/offline",
    ]);

    site["/offline"] = page(2);
    site["/_next/static/chunks/app-2.js"] = "two";
    watching = true;
    await keep();
    expect(gaps).toEqual([]);
    expect(Object.fromEntries(stores.get(SHELL)!)).toEqual({
      "/offline": page(2),
      "/_next/static/chunks/app-2.js": "two",
    });
  });

  it("keeps the old copy when the new one cannot be fetched", async () => {
    const site: Record<string, string> = {
      "/offline": page(1),
      "/_next/static/chunks/app-1.js": "one",
    };
    const { stores, keep } = phone(site);
    await keep();
    delete site["/offline"];
    await keep();
    expect(stores.get(SHELL)!.get("/offline")).toBe(page(1));
  });
});
