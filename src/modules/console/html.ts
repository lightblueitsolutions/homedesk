// The console's pages are plain HTML text (standard 8.1 §24.9). Everything put into a page is
// escaped here, unless it is a piece this file built itself.
export class Html {
  constructor(readonly text: string) {}
}

type Piece = Html | string | number | null | undefined | false | readonly Piece[];

const ESCAPES: Record<string, string> = {
  "&": "&amp;",
  "<": "&lt;",
  ">": "&gt;",
  '"': "&quot;",
  "'": "&#39;",
};

function show(piece: Piece): string {
  if (piece === null || piece === undefined || piece === false) return "";
  if (piece instanceof Html) return piece.text;
  if (typeof piece === "object") return piece.map(show).join("");
  return String(piece).replace(/[&<>"']/g, (c) => ESCAPES[c]!);
}

export function html(parts: TemplateStringsArray, ...pieces: Piece[]): Html {
  return new Html(parts.reduce((out, part, i) => out + show(pieces[i - 1]) + part));
}

/** Text that is already HTML. Only for this module's own fixed text, never for data. */
export const raw = (text: string): Html => new Html(text);
