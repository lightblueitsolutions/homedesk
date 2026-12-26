import { describe, expect, it } from "vitest";
import { html, raw } from "./html";

describe("console pages are built from escaped text", () => {
  it("escapes everything put into a page", () => {
    expect(html`<p title="${`"><script>`}">${"<b>&'"}</p>`.text).toBe(
      '<p title="&quot;&gt;&lt;script&gt;">&lt;b&gt;&amp;&#39;</p>',
    );
  });

  it("keeps pieces already built, joins lists and leaves out nothing-values", () => {
    const rows = ["a", "<"].map((x) => html`<li>${x}</li>`);
    expect(
      html`<ul>
        ${rows}${null}${undefined}${false}${0}
      </ul>`.text.replace(/\s+(?=<)/g, ""),
    ).toBe("<ul><li>a</li><li>&lt;</li>0</ul>");
    expect(html`${raw("<i>")}`.text).toBe("<i>");
  });
});
