import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import ts from "typescript";
import { describe, expect, it } from "vitest";

/**
 * In a screen, a save may not stand bare: without a net under it, a dropped connection leaves the
 * button on "Saving…" for good and nobody is told (DL-6225). A net is `keyedAnswer`, `answered`,
 * `useOnce`, a `.catch`, a try with a catch, or the money screens' `run`, which catches for them.
 */
function bareSaves(file: string, text: string): string[] {
  const source = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
  const found: string[] = [];
  const isBare = (call: ts.CallExpression) => {
    const what = call.expression;
    if (ts.isPropertyAccessExpression(what) && what.name.text === "catch") return false;
    const maker = ts.isCallExpression(what) ? what.expression.getText(source) : "";
    if (maker === "keyedAnswer") return false;
    // These answer "not reached" themselves.
    if (/^post(Json|Field|Locate)$/.test(what.getText(source))) return false;
    const hasOwnKey = call.arguments.some(
      (a) =>
        ts.isObjectLiteralExpression(a) &&
        a.properties.some((p) => p.name?.getText(source) === "requestKey"),
    );
    return maker === "keyed" || hasOwnKey;
  };
  const walk = (node: ts.Node, hasNet: boolean): void => {
    if (ts.isTryStatement(node) && node.catchClause) {
      walk(node.tryBlock, true);
      walk(node.catchClause, hasNet);
      if (node.finallyBlock) walk(node.finallyBlock, hasNet);
      return;
    }
    if (
      ts.isAwaitExpression(node) &&
      !hasNet &&
      ts.isCallExpression(node.expression) &&
      isBare(node.expression)
    )
      found.push(node.expression.getText(source));
    // A function runs later, so the net of the place where it is written does not hold it.
    const isRun = ts.isCallExpression(node) && node.expression.getText(source) === "run";
    ts.forEachChild(node, (child) => walk(child, ts.isFunctionLike(child) ? isRun : hasNet));
  };
  walk(source, false);
  return found;
}

describe("every save of a screen has a net (DL-6225)", () => {
  it("finds a bare save, and leaves one with a net alone", () => {
    for (const bare of [
      "const f = async () => { await keyed(save)(values); };",
      "const f = async () => { await save({ id, requestKey: key }); };",
      "const f = async () => { await actions.save({ id, requestKey: key }); };",
      "const f = async () => { try { list.map(async () => { await keyed(save)(1); }); } catch {} };",
    ])
      expect(bareSaves("a.tsx", bare), bare).toHaveLength(1);
    for (const safe of [
      "const f = async () => { await keyedAnswer(save)(values); };",
      "const f = async () => { await keyed(save)(values).catch(() => null); };",
      "const f = async () => { await answered(() => save({ id, requestKey: key })); };",
      "const f = async () => { try { await save({ id, requestKey: key }); } catch { show(); } };",
      "const f = () => run(async () => { return await save({ id, requestKey: key }); });",
    ])
      expect(bareSaves("a.tsx", safe), safe).toEqual([]);
  });

  it("gives every save of the product a name of its own", () => {
    const names = new Map<string, Set<string>>();
    for (const f of execFileSync("git", ["ls-files", "src/**/*.tsx", "src/**/*.ts"], {
      encoding: "utf8",
    }).split("\n")) {
      if (!f || /\.test\.|\/idempotency\//.test(f)) continue;
      const text = readFileSync(f, "utf8");
      for (const [, save, name] of text.matchAll(
        /\bkeyed(?:Answer)?\(\s*([^,()]+),\s*"([^"]+)",?\s*\)/g,
      ))
        names.set(name!, (names.get(name!) ?? new Set()).add(`${f}: ${save}`));
    }
    expect(names.size).toBeGreaterThan(150);
    expect([...names].filter(([, saves]) => saves.size > 1)).toEqual([]);
  });

  it("holds for all of them", () => {
    const files = execFileSync("git", ["ls-files", "src/**/*.tsx", "src/**/*.ts"], {
      encoding: "utf8",
    })
      .split("\n")
      .filter((f) => f && !/\.test\./.test(f));
    const bare = files.flatMap((f) => {
      const text = readFileSync(f, "utf8");
      if (!/^\s*"use client"/m.test(text.slice(0, 300))) return [];
      return bareSaves(f, text).map((c) => `${f}: ${c.replace(/\s+/g, " ").slice(0, 80)}`);
    });
    expect(files.length).toBeGreaterThan(500);
    expect(bare).toEqual([]);
  });
});
