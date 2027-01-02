// Puts into each browser file only the words that its own code uses (DL-5750).
//
// The whole English list is about 120 KB compressed, and every page used to load all of it. While
// Next.js builds a file for the browser, this loader looks for the language keys written in it and
// adds just those texts to the file. The browser's own list starts empty and is filled by the files
// a page loads. On the server the whole list stays as it is.
//
// If a text is missing all the same, the page asks for the whole list (all-words.ts) and draws itself
// again, and the browser tests fail.
//
// What counts as a use, anywhere in the file: a key ("jobs.card.title"), the start of a key that is
// finished later (`jobs.status.${status}`, "jobs.card"), which brings every text under it, and
// en.messaging.events. The name of a language file alone brings nothing (`legal.${page}`). When the code cannot show a key, because it comes from the server or from
// another file, the screen names the section itself: usesWords("access.permissions").
/* eslint-disable @typescript-eslint/no-require-imports -- Turbopack loads a loader as CommonJS. */
const fs = require("node:fs");
const path = require("node:path");

const LOCALE = path.join(__dirname, "../../locales/en");
const LIST = path.join(LOCALE, "index.generated.ts");
const ALL = path.join(__dirname, "all-words.ts");
// The console's words never reach a browser file (standard 8.1 section 24.1).
const SERVER_ONLY = new Set(["console"]);
/** Answers that any module may get without naming them, see translate(). */
const ALWAYS = ["core.errors.noConnection", "core.errors.madeAlready"];

/** Every language file by its name. */
function readTexts() {
  const texts = {};
  for (const name of fs.readdirSync(LOCALE).sort()) {
    const file = name.replace(/\.json$/, "");
    if (file !== name && !SERVER_ONLY.has(file))
      texts[file] = JSON.parse(fs.readFileSync(path.join(LOCALE, name), "utf8"));
  }
  return texts;
}

const isSection = (v) => v !== null && typeof v === "object";

/** Copies the text or section at `keys` from `texts` into `into`. */
function take(texts, into, keys) {
  let from = texts;
  let to = into;
  for (const key of keys.slice(0, -1)) {
    to = to[key] ??= {};
    from = from[key];
  }
  const last = keys.at(-1);
  const found = from[last];
  to[last] = isSection(found) ? structuredClone(found) : found;
}

/**
 * Copies what `written` stands for: a text, a section, or everything that starts with it. The name of
 * a file alone is also an ordinary word ("jobs"), so it brings the file only where it is meant.
 */
function takeWritten(texts, into, written, { isStart = false, isFile = false } = {}) {
  const keys = written.split(".");
  let node = texts;
  const done = [];
  for (let i = 0; i < keys.length; i += 1) {
    if (!isSection(node)) return;
    if (Object.hasOwn(node, keys[i])) {
      node = node[keys[i]];
      done.push(keys[i]);
      continue;
    }
    if (done.length === 0) return;
    // A name with dots in it (access.permissions."jobs.cancel"), or the start of one.
    const rest = keys.slice(i).join(".");
    if (Object.hasOwn(node, rest)) return take(texts, into, [...done, rest]);
    // "settings." alone starts many things that are no texts, such as the names of permissions.
    if (rest === "" ? done.length > 1 : isStart)
      for (const name of Object.keys(node))
        if (name.startsWith(rest)) take(texts, into, [...done, name]);
    return;
  }
  if (done.length > 1 || isFile) take(texts, into, done);
}

const WRITTEN = /(["'`])([a-z][A-Za-z0-9]*\.[A-Za-z0-9_.-]*)(\1|\$\{)/g;
const FROM_LIST = /\ben((?:\.[A-Za-z_]\w*)+)/g;

/** The part of `texts` that the code of one file uses. */
function wordsIn(code, texts) {
  const words = {};
  for (const [, , written, end] of code.matchAll(WRITTEN))
    takeWritten(texts, words, written, { isStart: end === "${" });
  if (code.includes("index.generated"))
    for (const [, written] of code.matchAll(FROM_LIST))
      takeWritten(texts, words, written.slice(1), { isFile: true });
  return words;
}

/** The directives a file may begin with, which must stay in front of everything else. */
const DIRECTIVES = /^(?:\s|\/\/[^\n]*\n|\/\*[\s\S]*?\*\/|"use [a-z]+"\s*;?|'use [a-z]+'\s*;?)*/;

module.exports = function pageWords(code) {
  const texts = readTexts();
  // The build keeps its results from the last time: a change here or in a text makes them anew.
  this.addDependency(__filename);
  for (const file of Object.keys(texts)) this.addDependency(path.join(LOCALE, `${file}.json`));
  if (this.resourcePath === ALL) return `export const all = ${JSON.stringify(texts)};`;
  if (this.resourcePath === LIST) {
    const words = {};
    for (const key of ALWAYS) takeWritten(texts, words, key);
    return `export const en = ${JSON.stringify(words)};`;
  }
  const words = wordsIn(code, texts);
  if (Object.keys(words).length === 0) return code;
  const at = DIRECTIVES.exec(code)[0].length;
  // On the same line, so that every line keeps its number in an error report.
  return `${code.slice(0, at)}import { addWords as __addWords } from "@/core/i18n/add-words"; __addWords(${JSON.stringify(words)}); ${code.slice(at)}`;
};
module.exports.wordsIn = wordsIn;
module.exports.readTexts = readTexts;
