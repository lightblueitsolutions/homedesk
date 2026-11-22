// Shared by the build gate (scripts/check-no-checkbox.mjs) and its unit test.
// Patterns are assembled from pieces so this file never matches its own scan.
const word = ["check", "box"].join("");
const Word = word[0].toUpperCase() + word.slice(1);

export const patterns = [
  {
    name: `input type ${word}`,
    re: new RegExp(`type\\s*[=:]\\s*\\{?\\s*["'\`]${word}["'\`]`, "i"),
  },
  { name: `role ${word}`, re: new RegExp(`role\\s*[=:]\\s*\\{?\\s*["'\`]${word}["'\`]`, "i") },
  {
    name: `${Word} component import`,
    re: new RegExp(`import[^;]*\\b\\w*${Word}\\w*\\b[^;]*from`, "i"),
  },
  { name: `${Word} component use`, re: new RegExp(`<\\s*\\w*${Word}\\w*[\\s/>]`) },
  { name: `${word} selector`, re: new RegExp(`input\\[type=["']?${word}`, "i") },
];

/** Returns a list of { name, line } for every banned pattern found in `text`. */
export function scanText(text) {
  const hits = [];
  text.split("\n").forEach((line, i) => {
    for (const p of patterns) if (p.re.test(line)) hits.push({ name: p.name, line: i + 1 });
  });
  return hits;
}
