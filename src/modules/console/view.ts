import { randomBytes } from "node:crypto";
import { CONSOLE_HEADERS } from "@/core/auth/console-address";
import { t } from "@/core/i18n";
import words from "@/locales/en/console.json";
import { html, raw, type Html } from "./html";
import type { Field, FormSpec, Option } from "./forms";

// How every console page looks (standard 8.1 §24.9): system font, black on white, the browser's own
// links and buttons, plain tables. One small script of our own, no outside file of any kind.

const STYLE = `
:root{color-scheme:light}
body{font:16px/1.5 system-ui,sans-serif;color:#000;background:#fff;margin:0;padding:12px 16px}
h1{font-size:1.4em;margin:16px 0 8px}h2{font-size:1.15em;margin:28px 0 8px}p{margin:8px 0;max-width:70ch}
nav a,.pages a,.row a{display:inline-block;padding:10px 14px 10px 0;min-height:24px}
.box{overflow-x:auto;max-width:100%}
table{border-collapse:collapse}th,td{border:1px solid #767676;padding:8px;text-align:left;vertical-align:top}
.list td{white-space:nowrap}.list td.long{white-space:normal;min-width:16em}
label{display:block;margin:12px 0 0;font-weight:bold}.hint{display:block;max-width:70ch}
input,select,textarea,button{font:inherit;box-sizing:border-box;min-height:44px;max-width:100%}
input,select,textarea{display:block;width:26em;padding:8px;border:1px solid #595959;background:#fff;color:#000}
button{padding:8px 16px;margin:12px 8px 0 0}td button{margin:0 0 0 8px}
.filters{display:flex;flex-wrap:wrap;gap:0 12px;align-items:end}.filters input,.filters select{width:15em}
.red{color:#b00000}.say{border:2px solid #000;padding:8px 12px;margin:12px 0}
pre,code{font:1em/1.6 ui-monospace,monospace;overflow-wrap:anywhere;white-space:pre-wrap}
.qr{display:block;border:1px solid #767676}`;

const SCRIPT = `
document.addEventListener("click",async function(e){
var b=e.target.closest("button[data-copy],button[data-eye],button[data-save]");if(!b)return;
if(b.dataset.copy!==undefined){try{await navigator.clipboard.writeText(b.dataset.copy);b.textContent=b.dataset.done}catch(x){}}
if(b.dataset.eye!==undefined){var i=document.getElementById(b.dataset.eye);var h=i.type==="password";i.type=h?"text":"password";b.textContent=h?b.dataset.hide:b.dataset.show;b.setAttribute("aria-pressed",String(h))}
if(b.dataset.save!==undefined){var a=document.createElement("a");a.href=URL.createObjectURL(new Blob([b.dataset.save],{type:"text/plain"}));a.download=b.dataset.name;a.click()}
});
document.addEventListener("submit",function(e){var f=e.target;if(f.dataset.sent){e.preventDefault();return}f.dataset.sent="1"});
addEventListener("pageshow",function(){document.querySelectorAll("form").forEach(function(f){delete f.dataset.sent})});
document.querySelectorAll("time").forEach(function(x){x.textContent=new Intl.DateTimeFormat("en-GB",{dateStyle:"medium",timeStyle:"short"}).format(new Date(x.dateTime))});
addEventListener("hashchange",function(){location.reload()});
var h=document.getElementById("from-link");if(h&&location.hash.length>1){h.value=location.hash.slice(1);history.replaceState(null,"",location.pathname)}`;

export interface Page {
  title: string;
  body: Html;
  /** Only a signed-in page has it: the header then shows the Product ID, the menu and Sign out. */
  productId?: string;
  status?: number;
}

const MENU = ["", "new-company", "support", "plans", "sms-texts", "activity", "admins"] as const;

export function page(p: Page): Response {
  const nonce = randomBytes(16).toString("base64");
  const menu = MENU.map(
    (m) => html`<a href="/${m}">${t(`console.menu.${m === "" ? "home" : camel(m)}`)}</a>`,
  );
  const doc = html`<!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="robots" content="noindex, nofollow" />
        <title>${p.title} · ${t("console.name")}</title>
        <style nonce="${nonce}">
          ${raw(STYLE)}
        </style>
      </head>
      <body>
        <header>
          <strong>${t("console.name")}</strong> ·
          ${t("shell.product.name")}${
            p.productId
              ? html` · ${t("console.productId")} <code>${p.productId}</code>
                  <form method="post" action="/sign-out">
                    <button>${t("console.signOut")}</button>
                  </form>
                  <nav aria-label="${t("console.menu.label")}">${menu}</nav>`
              : null
          }
        </header>
        <main>
          <h1>${p.title}</h1>
          ${p.body}
        </main>
        <script nonce="${nonce}">
          ${raw(SCRIPT)};
        </script>
      </body>
    </html>`;
  return new Response(doc.text, {
    status: p.status ?? 200,
    headers: {
      ...CONSOLE_HEADERS,
      "Content-Type": "text/html; charset=utf-8",
      "Content-Security-Policy":
        `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; ` +
        "form-action 'self'; base-uri 'none'; frame-ancestors 'none'",
    },
  });
}

export const camel = (s: string): string =>
  s.replace(/[-_.](\w)/g, (_, c: string) => c.toUpperCase());

/** A word of the language file by a key that came from the database; the key itself if unknown. */
export function word(group: keyof typeof words, key: string | null | undefined): string {
  if (!key) return t("console.notSet");
  const list = words[group] as unknown as Record<string, unknown>;
  const found = list[camel(key)];
  return typeof found === "string" ? t(`console.${group}.${camel(key)}`) : key;
}

/** What to tell the person about a refused action. */
export function errorText(outcome: string | undefined): string {
  const key = camel(outcome ?? "");
  return t(`console.errors.${Object.hasOwn(words.errors, key) ? key : "invalid"}`);
}

export const orNotSet = (v: string | number | null | undefined) =>
  v === null || v === undefined || v === "" ? t("console.notSet") : v;

export const say = (text: string | null | undefined): Html | null =>
  text ? html`<p class="say" role="alert">${text}</p>` : null;

export const moment = (iso: unknown): Html | string =>
  typeof iso === "string" && iso
    ? html`<time datetime="${iso}"
        >${new Date(iso).toISOString().slice(0, 16).replace("T", " ")} UTC</time
      >`
    : t("console.notSet");

export const copy = (text: string, what: string): Html =>
  html`<button
    type="button"
    data-copy="${text}"
    data-done="${t("console.copied")}"
    aria-label="${t("console.copyWhat", { what })}"
  >
    ${t("console.copy")}
  </button>`;

export const table = (heads: string[], rows: Html[], empty: string, label: string): Html =>
  rows.length === 0
    ? html`<p>${empty}</p>`
    : html`<div class="box" tabindex="0" role="region" aria-label="${label}">
        <table class="list">
          <thead>
            <tr>
              ${heads.map((h) => html`<th scope="col">${h}</th>`)}
            </tr>
          </thead>
          <tbody>
            ${rows}
          </tbody>
        </table>
      </div>`;

/** Two columns: what it is, and its value. */
export const facts = (rows: Array<[string, Html | string | number | null | undefined]>): Html =>
  html`<table>
    ${rows.map(
      ([k, v]) =>
        html`<tr>
          <th scope="row">${k}</th>
          <td>${typeof v === "object" && v !== null ? v : orNotSet(v)}</td>
        </tr>`,
    )}
  </table>`;

const options = (list: Option[], chosen: string): Html[] =>
  list.map(
    ([value, label]) =>
      html`<option value="${value}" ${value === chosen ? raw(" selected") : null}>
        ${label}
      </option>`,
  );

export function field(f: Field, id: string, typed?: string): Html {
  const value = typed ?? f.value ?? "";
  if (f.type === "hidden") return html`<input type="hidden" name="${f.name}" value="${value}" />`;
  const must = f.optional ? null : raw(" required");
  const hint = f.hint ? html`<span class="hint" id="${id}-hint">${f.hint}</span>` : null;
  const by = f.hint ? html` aria-describedby="${id}-hint"` : null;
  const max = f.max ? html` maxlength="${f.max}"` : null;
  const box =
    f.type === "select"
      ? html`<select id="${id}" name="${f.name}" ${must}${by}>
          ${options(f.options ?? [], value)}
        </select>`
      : f.type === "area"
        ? html`<textarea id="${id}" name="${f.name}" rows="4" ${must}${by}${max}>
${value}</textarea>`
        : html`<input
            id="${id}"
            name="${f.name}"
            type="${f.type ?? "text"}"
            value="${value}"
            autocomplete="${f.autocomplete ?? "off"}"
            ${f.inputmode ? html` inputmode="${f.inputmode}"` : null}${must}${by}${max}
          />`;
  const eye =
    f.type === "password"
      ? html`<button
          type="button"
          data-eye="${id}"
          data-show="${t("console.show")}"
          data-hide="${t("console.hide")}"
          aria-pressed="false"
        >
          ${t("console.show")}
        </button>`
      : null;
  return html`<label for="${id}">${f.label}${f.optional ? ` ${t("console.optional")}` : ""}</label
    >${hint}${box}${eye}`;
}

/** The field for a fresh second step. Shown only when the last one is over 5 minutes old. */
export const CODE_FIELD = (): Field => ({
  name: "second_step",
  label: t("console.secondStep.label"),
  hint: t("console.secondStep.hint"),
  autocomplete: "one-time-code",
  max: 20,
});

export function form(
  spec: FormSpec,
  o: { fresh: boolean; typed?: Record<string, string>; error?: string | null },
): Html {
  const fields = [...spec.fields, ...(o.fresh ? [] : [CODE_FIELD()])];
  return html`<section aria-labelledby="${spec.id}">
    <h2 id="${spec.id}">${spec.title}</h2>
    ${spec.intro ? html`<p>${spec.intro}</p>` : null}${say(o.error)}
    <form method="post" autocomplete="off">
      <input type="hidden" name="form" value="${spec.id}" />${fields.map((f) =>
        field(
          f,
          `${spec.id}-${f.name}`,
          // A one-time code is never put back into the page.
          f.name === "second_step" ? undefined : o.typed?.[f.name],
        ),
      )}<button>${spec.submit}</button>
    </form>
  </section>`;
}
