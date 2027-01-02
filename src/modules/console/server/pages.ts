import "server-only";
import { randomUUID } from "node:crypto";
import { SMS_EVENTS } from "@/modules/sms/model";
import { MODULE_KEYS } from "@/modules/platform/model";
import { toE164 } from "@/core/phone/phone";
import { addressProblems, cleanAddress, type AddressCatalogue } from "@/core/address/model";
import type { Field, FormSpec, Option, Typed } from "../forms";
import { html, type Html } from "../html";
import { dayText, daysLeft, money, newBackupCodes, normaliseCode, termLength } from "../model";
import { camel, copy, facts, moment, orNotSet, say, table, word } from "../view";
import { t } from "../words";
import { auth, hash, read, type Out, type Visitor } from "./door";
import { cut } from "./http";

// The console's signed-in pages (standard 8.1 §24.6, §24.8). Each loads what it shows through the
// one reading door and lists its forms; answer.ts checks, saves and shows the result.

export interface Ask {
  visitor: Visitor;
  query: URLSearchParams;
  /** The company site's address, for a company's one-time links. */
  site: string;
}

export interface Loaded {
  title: string;
  top?: Html | null;
  forms?: FormSpec[];
  bottom?: Html | null;
  data: Out;
}

/** null: there is no such page or company. A read that found no open session has status "none". */
export type Loader = (ask: Ask, part: string) => Promise<Loaded | null>;

type Row = Record<string, string | number | boolean | null> & Record<string, unknown>;
const rowsOf = (v: unknown): Row[] => (Array.isArray(v) ? (v as Row[]) : []);
const text = (v: unknown): string => (v === null || v === undefined ? "" : String(v));
const orNull = (v: unknown): string | null => (v === null || v === undefined ? null : String(v));

const STATUSES = ["active", "read_only", "suspended", "scheduled_for_removal", "removed"];
const pick = (group: Parameters<typeof word>[0], keys: readonly string[]): Option[] =>
  keys.map((k) => [k, word(group, k)]);
const plansOf = (d: Out): Option[] =>
  rowsOf(d.plans).map((p) => [
    text(p.key),
    p.is_active === false ? t("console.company.oldPlan", { plan: text(p.name) }) : text(p.name),
  ]);
/** A list that always holds what is saved now, so opening a form never changes it. */
const keep = (list: Option[], now: unknown): Option[] =>
  !now || list.some(([v]) => v === now) ? list : [[text(now), text(now)], ...list];
const yesNo = (): Option[] => [
  ["true", t("console.yes")],
  ["false", t("console.no")],
];
const choose = (list: Option[]): Option[] => [["", t("console.choose")], ...list];

const reason = (hint?: string): Field => ({
  name: "reason",
  label: t("console.fields.reason"),
  max: 300,
  ...(hint ? { hint } : {}),
});
const once = (): Field => ({ name: "request_key", label: "", type: "hidden", value: randomUUID() });
const day = (name: string, label: string, value?: string | null): Field => ({
  name,
  label,
  type: "date",
  // The database takes no other days (DL-5607).
  days: ["2000-01-01", "2100-12-31"],
  ...(value ? { value } : {}),
});
const flag = (v: string | undefined) => v === "true";

const term = (from: unknown, to: unknown): string => {
  if (!from || !to) return t("console.notSet");
  const n = termLength(text(from), text(to));
  if ("days" in n && Number.isNaN(n.days)) return `${text(from)} - ${text(to)}`;
  const size =
    "months" in n
      ? t("console.term.months", { n: n.months })
      : t("console.term.days", { n: n.days });
  return t("console.term.line", { from: dayText(text(from))!, to: dayText(text(to))!, size });
};

/** The end date with days left: red text at 30 days or fewer (§24.6). */
function ending(end: unknown, today: unknown): Html | string {
  if (!end) return t("console.notSet");
  const n = daysLeft(text(end), text(today));
  if (Number.isNaN(n)) return text(end);
  const left =
    n > 0
      ? t("console.left.days", { n })
      : n === 0
        ? t("console.left.today")
        : t(n === -1 ? "console.left.agoOne" : "console.left.ago", { n: -n });
  return html`<span${n <= 30 ? html` class="red"` : null}>${dayText(text(end))}, ${left}</span>`;
}

const link = (href: string, label: string) => html`<a href="${href}">${label}</a>`;

function pager(d: Out, path: string, query: URLSearchParams): Html | null {
  const [at, size, total] = [Number(d.page), Number(d.page_size), Number(d.total)];
  const to = (n: number) => {
    const q = new URLSearchParams(query);
    q.delete("done");
    q.set("page", String(n));
    return `${path}?${q}`;
  };
  const last = Math.max(1, Math.ceil(total / size));
  if (last === 1 && at === 1) return null;
  return html`<p class="pages">
    ${at > 1 ? link(to(at - 1), t("console.pages.before")) : null}
    ${t("console.pages.at", { at, last })}
    ${at < last ? link(to(at + 1), t("console.pages.after")) : null}
  </p>`;
}

/** A one-time link, shown once. Extra links open the person's own mail or WhatsApp. */
const linkOnce = (href: string, expires: unknown, extra?: Html): Html =>
  html`<div class="say" role="status">
    <p>${t("console.once.link")} ${moment(expires)}</p>
    <pre id="once">${href}</pre>
    ${copy(href, t("console.once.what"))}${extra}
  </div>`;

// ---------------------------------------------------------------------------
// The main table
// ---------------------------------------------------------------------------
const home: Loader = async ({ visitor, query }) => {
  const asked = Object.fromEntries(
    ["q", "status", "plan", "ending", "page"].map((k) => [k, cut(query.get(k) ?? "", 100)]),
  );
  const d = await read(visitor, "home", asked);
  if (d.status !== "open") return { title: "", data: d };
  const H = (k: string) => t(`console.home.${k}`);
  const box = (name: string, label: string, list: Option[]) =>
    html`<div>
      <label for="f-${name}">${label}</label
      ><select id="f-${name}" name="${name}">
        ${[["", t("console.any")] as Option, ...list].map(
          ([v, l]) =>
            html`<option value="${v}" ${v === asked[name] ? html` selected` : null}>${l}</option>`,
        )}
      </select>
    </div>`;
  const rows = rowsOf(d.rows).map((r) => {
    const org = text(r.organisation_id);
    const next = r.next_term as Row | null;
    const paid = r.latest_payment as Row | null;
    return html`<tr>
      <th scope="row">${link(`/company/${org}`, text(r.name))}</th>
      <td><code>${org}</code>${copy(org, t("console.home.idOf", { name: text(r.name) }))}</td>
      <td>${word("status", orNull(r.status))}</td>
      <td>${orNotSet(orNull(r.plan))}</td>
      <td>
        ${term(r.term_start, r.term_end)}${
          next
            ? html`<br />${t("console.home.next", { term: term(next.term_start, next.term_end) })}`
            : null
        }
      </td>
      <td>${ending(r.end_date, r.today)}</td>
      <td>
        ${paid ? dayText(text(paid.paid_on)) : t("console.home.noPayment")}<br />${link(`/company/${org}/payments`, H("showAll"))}
      </td>
      <td>${orNotSet(dayText(orNull(r.subscriber_since)))}</td>
    </tr>`;
  });
  return {
    title: H("title"),
    data: d,
    top: html`<form method="get" class="filters" role="search">
        <div>
          <label for="f-q">${H("search")}</label
          ><input id="f-q" name="q" type="search" maxlength="100" value="${asked.q}" />
        </div>
        ${box("status", H("status"), pick("status", STATUSES))}${box("plan", H("plan"), plansOf(d))}${box("ending", H("ending"), [["30", H("within30")]])}<button>
          ${H("show")}
        </button>
      </form>
      <p>${t("console.home.count", { n: Number(d.total) })}</p>
      ${table(
        ["name", "organisationId", "status", "plan", "term", "endDate", "payments", "since"].map(H),
        rows,
        H("none"),
        H("title"),
      )}${pager(d, "/", query)}`,
  };
};

// ---------------------------------------------------------------------------
// One company
// ---------------------------------------------------------------------------
const C = (k: string, v?: Record<string, string | number>) => t(`console.company.${k}`, v);
const PARTS = ["plan", "term", "payments", "state", "sms", "settings"] as const;

/** Loads one company, or tells that there is none, for each of its pages. */
const company =
  (show: (c: Row, org: string, ask: Ask, d: Out) => Loaded | null, what?: string): Loader =>
  async (ask, org) => {
    const d = await read(ask.visitor, "company", { org });
    if (d.status !== "open") return { title: "", data: d };
    if (!d.company) return null;
    const page = show(d.company as Row, org, ask, d);
    if (!page || !what) return page;
    const gone = (d.company as Row).status === "removed";
    return {
      ...page,
      ...(gone ? { forms: [] } : {}),
      title: t("console.company.pageTitle", { page: C(`pages.${what}`), name: page.title }),
      top: html`<p>${link(`/company/${org}`, C("back"))}</p>
        ${gone ? say(t("console.errors.removed")) : null}${page.top}`,
    };
  };

/** Every term, the cancelled ones too: they stay on record. */
const termTable = (c: Row, org: string): Html =>
  table(
    [t("console.home.plan"), t("console.home.term"), t("console.home.status"), C("change")],
    rowsOf(c.terms).map(
      (x) =>
        html`<tr>
          <td>${orNull(x.plan)}</td>
          <td>${term(x.term_start, x.term_end)}</td>
          <td>${word("termStatus", text(x.status))}</td>
          <td>
            ${x.status === "active" ? link(`/company/${org}/term?term=${text(x.id)}`, C("change")) : null}
          </td>
        </tr>`,
    ),
    C("noTerms"),
    C("terms"),
  );

const overview = company((c, org, _ask, d) => {
  const on = (m: Row) => t(m.is_on ? "console.on" : "console.off");
  return {
    title: text(c.name),
    data: d,
    top: html`<p class="row">
        ${PARTS.map((p) => html`${link(`/company/${org}/${p}`, C(`pages.${p}`))} `)}${link(`/support?org=${org}`, t("console.menu.support"))}
      </p>
      ${c.status === "scheduled_for_removal" ? html`<p class="red">${C("removal", { n: Number(c.removal_days_left) })} ${link(`/company/${org}/remove`, C("pages.remove"))}</p>` : null}
      <h2>${C("subscription")}</h2>
      ${facts([
        [
          t("console.home.organisationId"),
          html`<code>${org}</code>${copy(org, t("console.home.organisationId"))}`,
        ],
        [C("legalName"), orNull(c.legal_name)],
        [
          t("console.home.status"),
          html`${word("status", orNull(c.status))} (${moment(c.status_changed_at)})`,
        ],
        [t("console.home.plan"), orNull(c.plan)],
        [
          C("waitingPlan"),
          c.pending_plan
            ? C("from", {
                plan: text(c.pending_plan),
                day: dayText(orNull(c.pending_plan_from)) ?? "",
              })
            : t("console.none"),
        ],
        [C("cycle"), word("cycle", orNull(c.billing_cycle))],
        [t("console.home.endDate"), ending(c.end_date, c.today)],
        [
          C("branches"),
          C("branchesOf", {
            used: Number(c.branches_used),
            allowed: text(c.allowed_branches ?? t("console.notSet")),
          }),
        ],
        [
          C("extraBranches"),
          c.extra_branches === null
            ? t("console.notSet")
            : html`${Number(c.extra_branches)}, ${C("due")}
              ${money(orNull(c.extra_branch_due), orNull(c.plan_currency)) ?? t("console.notSet")}`,
        ],
        [C("appointments"), t(c.has_appointments ? "console.on" : "console.off")],
        [C("created"), moment(c.created_at)],
      ])}
      <h2>${C("terms")}</h2>
      ${termTable(c, org)}
      <h2>${C("modules")}</h2>
      ${table(
        [C("module"), C("now"), C("fromPlan"), C("override"), t("console.fields.reason")],
        rowsOf(c.modules).map(
          (m) =>
            html`<tr>
              <td>${word("modules", text(m.key))}</td>
              <td>${on(m)}</td>
              <td>${t(m.from_plan ? "console.on" : "console.off")}</td>
              <td>${m.is_required ? C("required") : word("override", text(m.state))}</td>
              <td class="long">${orNull(m.reason)}</td>
            </tr>`,
        ),
        t("console.none"),
        C("modules"),
      )}
      <h2>${C("maps")}</h2>
      <p>${C("mapsHint")}</p>
      ${table(
        [C("month"), C("loads")],
        rowsOf(c.map_months).map(
          (m) =>
            html`<tr>
              <td>${text(m.month)}</td>
              <td>${Number(m.loads)}</td>
            </tr>`,
        ),
        C("noMaps"),
        C("maps"),
      )}
      <h2>${C("history")}</h2>
      ${table(
        [C("when"), C("fromTo"), t("console.fields.reason"), C("by")],
        rowsOf(c.history).map(
          (h) =>
            html`<tr>
              <td>${moment(h.at)}</td>
              <td>
                ${h.from ? C("moved", { from: word("status", text(h.from)), to: word("status", text(h.to)) }) : word("status", text(h.to))}
              </td>
              <td class="long">${orNull(h.reason)}</td>
              <td>${word("by", text(h.by))}</td>
            </tr>`,
        ),
        t("console.none"),
        C("history"),
      )}`,
  };
});

const plan = company((c, org, _ask, d) => {
  const free = rowsOf(c.modules).filter((m) => !m.is_required);
  return {
    title: text(c.name),
    data: d,
    top: html`<p>
      ${C("planNow", { plan: text(c.plan ?? t("console.notSet")) })}${c.pending_plan ? ` ${C("waitingPlan")}: ${C("from", { plan: text(c.pending_plan), day: dayText(orNull(c.pending_plan_from)) ?? "" })}` : ""}
    </p>`,
    forms: [
      {
        id: "change_plan",
        action: "change_plan",
        org,
        title: C("changePlan"),
        intro: C("changePlanHint"),
        submit: C("changePlan"),
        fields: [
          {
            name: "plan_key",
            label: t("console.home.plan"),
            type: "select",
            options: plansOf(d),
            value: text(c.plan_key),
          },
          {
            name: "billing_cycle",
            label: C("cycle"),
            type: "select",
            options: pick("cycle", ["monthly", "yearly"]),
            value: text(c.billing_cycle),
          },
        ],
        done: (o) =>
          o.effect === "later" ? "planLater" : o.effect === "kept" ? "planKept" : "planNow",
      },
      {
        id: "set_override",
        action: "set_override",
        org,
        title: C("modules"),
        intro: C("overrideHint"),
        submit: t("console.save"),
        fields: [
          {
            name: "module_key",
            label: C("module"),
            type: "select",
            options: choose(
              free.map((m) => [
                text(m.key),
                `${word("modules", text(m.key))} (${word("override", text(m.state))})`,
              ]),
            ),
          },
          {
            name: "state",
            label: C("override"),
            type: "select",
            options: pick("override", ["from_plan", "on", "off"]),
          },
          { ...reason(), optional: true },
        ],
      },
      {
        id: "set_appointments",
        action: "set_appointments",
        org,
        title: C("appointments"),
        intro: C("appointmentsHint"),
        submit: t("console.save"),
        fields: [
          {
            name: "on",
            label: C("appointments"),
            type: "select",
            options: [
              ["true", t("console.on")],
              ["false", t("console.off")],
            ],
            value: String(Boolean(c.has_appointments)),
          },
        ],
        values: (v) => ({ on: flag(v.on) }),
      },
      {
        id: "set_branches",
        action: "set_branches",
        org,
        title: C("branches"),
        intro: C("branchesHint", { used: Number(c.branches_used) }),
        submit: t("console.save"),
        fields: [
          {
            name: "allowed_branches",
            label: C("allowed"),
            inputmode: "numeric",
            max: 4,
            value: text(c.allowed_branches),
          },
        ],
      },
    ],
  };
}, "plan");

const terms = company((c, org, ask, d) => {
  const one = rowsOf(c.terms).find((x) => x.id === ask.query.get("term"));
  const forms: FormSpec[] = [
    {
      id: "add_term",
      action: "add_term",
      org,
      title: C("addTerm"),
      intro: C("addTermHint"),
      submit: C("addTerm"),
      fields: [day("term_start", C("start")), day("term_end", C("end")), reason()],
    },
  ];
  if (one) {
    const chosen: Field = { name: "term_id", label: "", type: "hidden", value: text(one.id) };
    forms.unshift(
      {
        id: "change_term",
        action: "change_term",
        org,
        title: C("changeTerm"),
        intro: C("changeTermHint", { term: term(one.term_start, one.term_end) }),
        submit: C("changeTerm"),
        fields: [
          chosen,
          day("term_start", C("start"), text(one.term_start)),
          day("term_end", C("end"), text(one.term_end)),
          reason(),
        ],
      },
      {
        id: "cancel_term",
        action: "cancel_term",
        org,
        title: C("cancelTerm"),
        intro: C("cancelTermHint", { term: term(one.term_start, one.term_end) }),
        submit: C("cancelTerm"),
        fields: [chosen, reason()],
        next: () => `/company/${org}/term`,
        // Known but not shown once the term is cancelled, so the form sent twice is answered twice.
        unseen: one.status !== "active",
      },
    );
    if (one.status !== "active") forms.shift();
  }
  return {
    title: text(c.name),
    data: d,
    top: termTable(c, org),
    forms,
  };
}, "term");

const payments: Loader = async (ask, org) => {
  const d = await read(ask.visitor, "payments", { org });
  if (d.status !== "open") return { title: "", data: d };
  if (!d.company) return null;
  const P = (k: string) => t(`console.pay.${k}`);
  const list = rowsOf(d.payments);
  const line = (p: Row) =>
    `${dayText(text(p.paid_on))}, ${money(text(p.amount), orNull(p.currency))}, ${text(p.reference ?? p.method)}`;
  const good = list.filter((p) => p.status === "recorded");
  const forms: FormSpec[] = [
    {
      id: "record_payment",
      action: "record_payment",
      org,
      title: P("record"),
      intro: P("recordHint"),
      submit: P("record"),
      fields: [
        { name: "amount", label: P("amount"), inputmode: "decimal", max: 14 },
        day("paid_on", P("paidOn")),
        { name: "method", label: P("method"), hint: P("methodHint"), max: 60 },
        { name: "reference", label: P("reference"), hint: P("referenceHint"), max: 120 },
        day("period_from", P("from")),
        day("period_to", P("to")),
        { name: "note", label: P("note"), optional: true, max: 300 },
        once(),
      ],
    },
  ];
  if (good.length)
    forms.push({
      id: "reverse_payment",
      action: "reverse_payment",
      org,
      title: P("reverse"),
      intro: P("reverseHint"),
      submit: P("reverse"),
      fields: [
        {
          name: "payment_id",
          label: P("which"),
          type: "select",
          options: choose(good.map((p) => [text(p.id), line(p)])),
        },
        reason(),
        once(),
      ],
    });
  const gone = (d.company as Row).status === "removed";
  return {
    title: t("console.company.pageTitle", {
      page: C("pages.payments"),
      name: text((d.company as Row).name),
    }),
    data: d,
    top: html`<p>${link(`/company/${org}`, C("back"))}</p>
      ${gone ? say(t("console.errors.removed")) : null}${table(
        [
          "paidOn",
          "amount",
          "reference",
          "method",
          "planPaid",
          "covers",
          "status",
          "who",
          "note",
        ].map(P),
        list.map(
          (p) =>
            html`<tr>
              <td>${dayText(text(p.paid_on))}</td>
              <td>
                ${p.kind === "reversal" ? "-" : ""}${money(text(p.amount), orNull(p.currency))}
              </td>
              <td>${orNotSet(orNull(p.reference))}</td>
              <td>${text(p.method)}</td>
              <td>${orNotSet(orNull(p.plan))}</td>
              <td>${term(p.period_from, p.period_to)}</td>
              <td>${word("payStatus", text(p.status))}</td>
              <td>${orNotSet(orNull(p.recorded_by))}<br />${moment(p.recorded_at)}</td>
              <td class="long">${orNull(p.note)}</td>
            </tr>`,
        ),
        P("none"),
        C("pages.payments"),
      )}`,
    forms: gone ? [] : forms,
  };
};

const state = company((c, org, _ask, d) => {
  const to = ["active", "read_only", "suspended", "scheduled_for_removal"].filter(
    (s) => s !== c.status && (s !== "scheduled_for_removal" || c.status === "suspended"),
  );
  return {
    title: text(c.name),
    data: d,
    top: html`<p>
      ${C("stateNow", { state: word("status", orNull(c.status)) })}
      ${c.status === "scheduled_for_removal" ? link(`/company/${org}/remove`, C("pages.remove")) : null}
    </p>`,
    forms: [
      {
        id: "set_state",
        action: "set_state",
        org,
        title: C("setState"),
        intro: C("setStateHint"),
        submit: C("setState"),
        fields: [
          {
            name: "status",
            label: C("moveTo"),
            type: "select",
            options: choose(pick("status", to)),
          },
          reason(C("reasonShown")),
        ],
      },
    ],
  };
}, "state");

const remove = company((c, org, _ask, d) => {
  if (c.status !== "scheduled_for_removal") return null;
  const wait = Number(c.removal_days_left);
  return {
    title: text(c.name),
    data: d,
    top: html`<p class="red">${C("removeWarning")}</p>
      <p>${C("removal", { n: wait })}</p>`,
    forms:
      wait > 0
        ? []
        : [
            {
              id: "remove",
              action: "remove",
              org,
              title: C("pages.remove"),
              submit: C("removeForGood"),
              fields: [
                { name: "confirm_name", label: C("typeName", { name: text(c.name) }), max: 160 },
                reason(),
              ],
              next: () => `/company/${org}`,
            },
          ],
  };
}, "remove");

const S = (k: string, v?: Record<string, string | number>) => t(`console.sms.${k}`, v);

const sms = company((c, org, _ask, d) => {
  const s = c.sms as unknown as Row;
  const entries = rowsOf(s.entries);
  return {
    title: text(c.name),
    data: d,
    top: html`<p${s.is_low ? html` class="red"` : null}>${S("balance", { n: Number(s.balance ?? 0) })}${s.is_low ? ` ${S("low")}` : ""}</p>
<p>${S("priceNow", { price: money(orNull(s.price ?? s.usual_price), orNull(c.plan_currency)) ?? t("console.notSet") })} ${s.price ? null : S("usual")}</p>
${table(
  [
    C("when"),
    S("kind"),
    S("credits"),
    t("console.pay.amount"),
    t("console.pay.reference"),
    t("console.pay.note"),
  ],
  entries.map(
    (e) =>
      html`<tr>
        <td>${moment(e.at)}</td>
        <td>${word("smsKind", text(e.kind))}</td>
        <td>${Number(e.credits)}</td>
        <td>${orNotSet(money(orNull(e.amount), orNull(e.currency)))}</td>
        <td>${orNotSet(orNull(e.reference))}</td>
        <td class="long">${orNull(e.note)}</td>
      </tr>`,
  ),
  S("noEntries"),
  C("pages.sms"),
)}`,
    forms: [
      {
        id: "top_up",
        action: "top_up",
        org,
        title: S("topUp"),
        submit: S("topUp"),
        fields: [
          { name: "credits", label: S("credits"), inputmode: "numeric", max: 7 },
          { name: "amount", label: t("console.pay.amount"), inputmode: "decimal", max: 14 },
          {
            name: "reference",
            label: t("console.pay.reference"),
            hint: t("console.pay.referenceHint"),
            max: 120,
          },
          { name: "note", label: t("console.pay.note"), max: 300 },
          once(),
        ],
        values: (v) => ({ ...v, credits: Number(v.credits) }),
      },
      ...(entries.length
        ? [
            {
              id: "correct",
              action: "correct",
              org,
              title: S("correct"),
              intro: S("correctHint"),
              submit: S("correct"),
              fields: [
                {
                  name: "entry_id",
                  label: S("which"),
                  type: "select",
                  options: choose(
                    entries.map((e) => [
                      text(e.id),
                      `${word("smsKind", text(e.kind))} ${Number(e.credits)}, ${text(e.note)}`,
                    ]),
                  ),
                },
                {
                  name: "direction",
                  label: S("direction"),
                  type: "select",
                  options: pick("direction", ["minus", "plus"]),
                },
                { name: "credits", label: S("credits"), inputmode: "numeric", max: 7 },
                { name: "note", label: t("console.fields.reason"), max: 300 },
                once(),
              ],
              values: (v) => ({ ...v, credits: Number(v.credits) }),
            } satisfies FormSpec,
          ]
        : []),
      {
        id: "set_sms_price",
        action: "set_sms_price",
        org,
        title: S("price"),
        intro: S("priceHint"),
        submit: t("console.save"),
        fields: [
          {
            name: "price",
            label: S("priceEach"),
            inputmode: "decimal",
            max: 8,
            value: text(s.price),
          },
          once(),
        ],
      },
    ],
  };
}, "sms");

const names = (type: "region" | "currency") => {
  const n = new Intl.DisplayNames("en", { type });
  return (code: string) => n.of(code) ?? code;
};
const same = (list: string[]): string[] => [...new Set(list)].sort();

/** The choices for currency, time zone and phone code: always from a list, never typed (P1A-011). */
function regionLists(lists: Out) {
  const countries = rowsOf(lists.countries);
  const [land, coin] = [names("region"), names("currency")];
  return {
    countries,
    currency: same(countries.map((c) => text(c.currency_code))).map((c): Option => [
      c,
      `${c}, ${coin(c)}`,
    ]),
    zone: (lists.time_zones as string[]).map((z): Option => [z, z.replaceAll("_", " ")]),
    phone: countries.map((c): Option => [
      text(c.phone_code),
      `${text(c.phone_code)} ${land(text(c.code))}`,
    ]),
    country: countries.map((c): Option => [text(c.code), land(text(c.code))]),
  };
}

const settings: Loader = async (ask, org) => {
  const lists = await read(ask.visitor, "lists");
  if (lists.status !== "open") return { title: "", data: lists };
  const r = regionLists(lists);
  const F = (k: string) => t(`console.settings.${k}`);
  return company(
    (c, id, _a, d) => ({
      title: text(c.name),
      data: d,
      forms: [
        {
          id: "save_settings",
          action: "save_settings",
          org: id,
          title: C("pages.settings"),
          submit: t("console.save"),
          fields: [
            { name: "display_name", label: F("displayName"), max: 120, value: text(c.name) },
            { name: "legal_name", label: C("legalName"), max: 120, value: text(c.legal_name) },
            {
              name: "currency_code",
              label: F("currency"),
              type: "select",
              options: keep(r.currency, c.currency_code),
              value: text(c.currency_code),
            },
            {
              name: "time_zone",
              label: F("timeZone"),
              type: "select",
              options: keep(r.zone, c.time_zone),
              value: text(c.time_zone),
            },
            {
              name: "phone_country_code",
              label: F("phoneCode"),
              type: "select",
              options: keep(
                r.phone.filter((p, i, a) => a.findIndex((x) => x[0] === p[0]) === i),
                c.phone_country_code,
              ),
              value: text(c.phone_country_code),
            },
            {
              name: "sign_in_method",
              label: F("method"),
              type: "select",
              options: pick("methods", ["password", "password_email_otp", "email_otp"]),
              value: text(c.sign_in_method),
            },
            {
              name: "idle_sign_out_minutes",
              label: F("idle"),
              hint: F("idleHint"),
              inputmode: "numeric",
              max: 5,
              value: text(c.idle_sign_out_minutes),
            },
            {
              name: "is_own_password_change_allowed",
              label: F("ownPassword"),
              type: "select",
              options: yesNo(),
              value: String(Boolean(c.is_own_password_change_allowed)),
            },
          ],
          values: (v) => ({
            ...v,
            idle_sign_out_minutes: Number(v.idle_sign_out_minutes),
            is_own_password_change_allowed: flag(v.is_own_password_change_allowed),
          }),
        },
      ],
    }),
    "settings",
  )(ask, org);
};

// ---------------------------------------------------------------------------
// Product-wide pages
// ---------------------------------------------------------------------------
const newCompany: Loader = async ({ visitor, site }) => {
  const d = await read(visitor, "lists");
  if (d.status !== "open") return { title: "", data: d };
  const r = regionLists(d);
  const N = (k: string, v?: Record<string, string | number>) => t(`console.onboard.${k}`, v);
  const country = (code: string | undefined) => r.countries.find((c) => c.code === code);
  const land = names("region");
  const places = {
    countries: r.countries.map((c) => ({
      code: text(c.code),
      hasStates: c.has_states === true,
      postalPattern: orNull(c.postal_pattern),
    })),
    states: rowsOf(d.states).map((s) => ({
      code: text(s.code),
      countryCode: text(s.country),
      name: text(s.name),
    })),
  } as AddressCatalogue;
  const mobile = (v: Record<string, string>) => {
    const code = text(country(v.country)?.phone_code);
    return toE164(v.owner_mobile ?? "", code) ?? v.owner_mobile ?? "";
  };
  return {
    title: N("title"),
    data: d,
    top: html`<p>${N("intro")}</p>`,
    forms: [
      {
        id: "onboard",
        action: "onboard",
        org: null,
        title: N("form"),
        submit: N("submit"),
        fields: [
          { name: "legal_name", label: C("legalName"), max: 120 },
          {
            name: "display_name",
            label: t("console.settings.displayName"),
            hint: N("displayHint"),
            optional: true,
            max: 120,
          },
          {
            name: "country",
            label: N("country"),
            hint: N("countryHint"),
            type: "select",
            options: choose(r.country),
          },
          {
            name: "currency_code",
            label: t("console.settings.currency"),
            optional: true,
            type: "select",
            options: [["", N("asCountry")], ...r.currency],
          },
          {
            name: "time_zone",
            label: t("console.settings.timeZone"),
            optional: true,
            type: "select",
            options: [["", N("asCountry")], ...r.zone],
          },
          {
            name: "plan_key",
            label: t("console.home.plan"),
            type: "select",
            options: choose(plansOf(d)),
          },
          {
            name: "billing_cycle",
            label: C("cycle"),
            type: "select",
            options: pick("cycle", ["monthly", "yearly"]),
          },
          { name: "allowed_branches", label: C("allowed"), inputmode: "numeric", max: 4 },
          {
            name: "appointments",
            label: C("appointments"),
            type: "select",
            options: [
              ["false", t("console.off")],
              ["true", t("console.on")],
            ],
          },
          { ...day("paid_until", N("firstEnd")), hint: N("firstEndHint") },
          { name: "owner_name", label: N("ownerName"), max: 120 },
          {
            name: "owner_mobile",
            label: N("ownerMobile"),
            hint: N("ownerMobileHint"),
            type: "tel",
            max: 20,
          },
          { name: "owner_email", label: N("ownerEmail"), type: "email", max: 254 },
          {
            name: "location_name",
            label: N("locationName"),
            hint: N("locationNameHint"),
            optional: true,
            max: 80,
          },
          { name: "location_address_line1", label: N("line1"), max: 120 },
          { name: "location_address_line2", label: N("line2"), optional: true, max: 120 },
          { name: "location_address_line3", label: N("line3"), optional: true, max: 120 },
          { name: "location_city", label: N("city"), max: 80 },
          {
            name: "location_state",
            label: N("state"),
            hint: N("stateHint"),
            optional: true,
            type: "select",
            options: [
              ["", N("stateNone")],
              ...places.states.map((s): Option => [s.code, `${s.name}, ${land(s.countryCode)}`]),
            ],
          },
          { name: "location_postal_code", label: N("postal"), optional: true, max: 12 },
          {
            name: "location_phone",
            label: N("locationPhone"),
            hint: N("locationPhoneHint"),
            optional: true,
            type: "tel",
            max: 20,
          },
          {
            name: "location_email",
            label: N("locationEmail"),
            hint: N("locationEmailHint"),
            optional: true,
            type: "email",
            max: 254,
          },
          once(),
        ],
        values: ({ country: code, ...v }) => {
          const c = country(code);
          if (!c) return { problem: "region" };
          // The first location is in the company's country, by the one address rule (DL-3342).
          const at = {
            line1: v.location_address_line1 ?? "",
            line2: v.location_address_line2 ?? "",
            line3: v.location_address_line3 ?? "",
            city: v.location_city ?? "",
            stateCode:
              places.states.find((s) => s.code === v.location_state && s.countryCode === code)
                ?.code ?? "",
            countryCode: text(code),
            postalCode: v.location_postal_code ?? "",
          };
          const problem = Object.values(addressProblems(at, places))[0];
          if (problem) return { problem };
          const place = cleanAddress(at, places);
          return {
            ...v,
            country_code: text(code),
            location_state: place.stateCode,
            location_postal_code: place.postalCode,
            currency_code: v.currency_code || c.currency_code,
            time_zone: v.time_zone || c.time_zone,
            phone_country_code: c.phone_code,
            allowed_branches: Number(v.allowed_branches),
            appointments: flag(v.appointments),
          };
        },
        result: (o, v) => {
          const org = text(o.organisation_id);
          const open = html`<p>${link(`/company/${org}`, N("open"))}</p>`;
          if (typeof o.token !== "string") return html`${say(N("repeat"))}${open}`;
          const href = `${site}/link/${o.token}`;
          const words = N("message", {
            name: v.owner_name ?? "",
            company: text(o.company),
            link: href,
            id: text(o.user_number),
          });
          const wa = `https://wa.me/${mobile(v).replace(/\D/g, "")}?text=${encodeURIComponent(words)}`;
          const mail = `mailto:${encodeURIComponent(v.owner_email ?? "")}?subject=${encodeURIComponent(N("subject", { company: text(o.company) }))}&body=${encodeURIComponent(words)}`;
          const theirs = html`<p>
              ${N("userId")}:
              <code>${text(o.user_number)}</code
              >${copy(text(o.user_number), t("console.support.userId"))}
            </p>
            <p class="row">${link(wa, N("whatsApp"))} ${link(mail, N("email"))}</p>`;
          return html`${linkOnce(href, o.expires_at, theirs)}${open}`;
        },
      },
    ],
  };
};

const HELP = [
  "unblock",
  "suspend",
  "unsuspend",
  "disable",
  "reenable",
  "link",
  "force_password",
  "cancel_force_password",
  "sign_out_everywhere",
  "reset_two_factor",
];

const support: Loader = async ({ visitor, query, site }) => {
  const d = await read(visitor, "none");
  const U = (k: string) => t(`console.support.${k}`);
  const org = (v: Typed) => v.org ?? "";
  // No list of people: the Organisation ID and the User ID that the person reads out.
  const person: Field[] = [
    {
      name: "org",
      label: t("console.home.organisationId"),
      inputmode: "numeric",
      max: 14,
      value: (query.get("org") ?? "").slice(0, 14),
    },
    {
      name: "user_number",
      label: U("userId"),
      hint: U("userIdHint"),
      inputmode: "numeric",
      max: 12,
    },
  ];
  return {
    title: U("title"),
    data: d,
    top: html`<p>${U("intro")}</p>`,
    forms: [
      {
        id: "support",
        action: "support",
        org,
        title: U("form"),
        submit: U("submit"),
        fields: [
          ...person,
          { name: "do", label: U("do"), type: "select", options: choose(pick("help", HELP)) },
          reason(U("reasonHint")),
        ],
        result: (o) =>
          typeof o.token === "string" ? linkOnce(`${site}/link/${o.token}`, o.expires_at) : null,
      },
      // Standard 8.1 §5.6: nobody in the company can do this.
      {
        id: "move_email",
        action: "support",
        org,
        title: U("moveTitle"),
        intro: U("moveIntro"),
        submit: U("moveSubmit"),
        fields: [
          ...person,
          {
            name: "new_email",
            label: U("newEmail"),
            hint: U("newEmailHint"),
            type: "email",
            max: 254,
            autocomplete: "off",
          },
          reason(U("moveReasonHint")),
        ],
        values: (v) => ({ ...v, do: "change_email" }),
      },
    ],
  };
};

const PRICES = [
  "monthly_price",
  "yearly_price",
  "extra_branch_monthly_price",
  "extra_branch_yearly_price",
] as const;
const L = (k: string, v?: Record<string, string | number>) => t(`console.plans.${k}`, v);

const plans: Loader = async ({ visitor }) => {
  const d = await read(visitor, "plans");
  if (d.status !== "open") return { title: "", data: d };
  const list = rowsOf(d.plans);
  const coin = orNull(list[0]?.currency_code);
  return {
    title: L("title"),
    data: d,
    top: table(
      [
        L("name"),
        L("offered"),
        L("branches"),
        ...PRICES.map((p) => L(camel(p))),
        L("modules"),
        C("change"),
      ],
      list.map(
        (p) =>
          html`<tr>
            <th scope="row">${text(p.name)}</th>
            <td>${t(p.is_active ? "console.yes" : "console.no")}</td>
            <td>${orNotSet(p.branches_included as number | null)}</td>
            ${PRICES.map(
              (k) => html`<td>${orNotSet(money(orNull(p[k]), orNull(p.currency_code)))}</td>`,
            )}
            <td class="long">
              ${rowsOf(p.modules)
                .filter((m) => m.is_on)
                .map((m) => word("modules", text(m.key)))
                .join(", ")}
            </td>
            <td>${link(`/plans/${text(p.plan_key)}`, C("change"))}</td>
          </tr>`,
      ),
      t("console.none"),
      L("title"),
    ),
    forms: [
      {
        id: "set_sms_default",
        action: "set_sms_default",
        org: null,
        title: L("smsPrice"),
        intro: L("smsPriceNow", { price: money(orNull(d.sms_price), coin) ?? t("console.notSet") }),
        submit: t("console.save"),
        fields: [
          {
            name: "price",
            label: S("priceEach"),
            inputmode: "decimal",
            max: 8,
            value: text(d.sms_price),
          },
          once(),
        ],
      },
    ],
  };
};

const onePlan: Loader = async ({ visitor }, key) => {
  const d = await read(visitor, "plans");
  if (d.status !== "open") return { title: "", data: d };
  const p = rowsOf(d.plans).find((x) => x.plan_key === key);
  if (!p) return null;
  const free = rowsOf(p.modules).filter((m) => !m.is_required);
  return {
    title: text(p.name),
    data: d,
    top: html`<p>${link("/plans", L("back"))}</p>`,
    forms: [
      {
        id: "set_plan",
        action: "set_plan",
        org: null,
        title: L("edit"),
        intro: L("editHint"),
        submit: t("console.save"),
        fields: [
          { name: "name", label: L("name"), max: 60, value: text(p.name) },
          {
            name: "is_active",
            label: L("offered"),
            type: "select",
            options: yesNo(),
            value: String(Boolean(p.is_active)),
          },
          {
            name: "branches_included",
            label: L("branches"),
            optional: true,
            inputmode: "numeric",
            max: 4,
            value: text(p.branches_included),
          },
          ...PRICES.map((k): Field => ({
            name: k,
            label: `${L(camel(k))} (${text(p.currency_code)})`,
            optional: true,
            inputmode: "decimal",
            max: 14,
            value: text(p[k]),
          })),
          ...free.map((m): Field => ({
            name: `module_${text(m.key)}`,
            label: word("modules", text(m.key)),
            type: "select",
            options: [
              ["true", L("included")],
              ["false", L("notIncluded")],
            ],
            value: String(Boolean(m.is_on)),
          })),
        ],
        values: (v) => ({
          plan_key: key,
          name: v.name,
          is_active: flag(v.is_active),
          // Empty means Not set: no price is ever made up.
          ...Object.fromEntries(["branches_included", ...PRICES].map((k) => [k, v[k] || null])),
          modules: Object.fromEntries(
            MODULE_KEYS.filter((k) => `module_${k}` in v).map((k) => [k, flag(v[`module_${k}`])]),
          ),
        }),
        next: () => "/plans",
      },
    ],
  };
};

const X = (k: string) => t(`console.texts.${k}`);

const smsTexts: Loader = async ({ visitor }) => {
  const d = await read(visitor, "sms_texts");
  if (d.status !== "open") return { title: "", data: d };
  const list = rowsOf(d.texts);
  const label = (x: Row) =>
    `${word("smsEvents", text(x.event))}, ${word("languages", text(x.language))}, ${text(x.dlt_id)} (${t(x.is_active ? "console.on" : "console.off")})`;
  return {
    title: X("title"),
    data: d,
    top: html`<p>${X("intro")}</p>
      ${table(
        [X("event"), X("language"), X("dlt"), X("body"), t("console.home.status"), X("added")],
        list.map(
          (x) =>
            html`<tr>
              <td>${word("smsEvents", text(x.event))}</td>
              <td>${word("languages", text(x.language))}</td>
              <td>${text(x.dlt_id)}</td>
              <td class="long">${text(x.body)}</td>
              <td>${t(x.is_active ? "console.on" : "console.off")}</td>
              <td>${moment(x.created_at)}</td>
            </tr>`,
        ),
        X("none"),
        X("title"),
      )}`,
    forms: [
      {
        id: "add_template",
        action: "add_template",
        org: null,
        title: X("add"),
        submit: X("add"),
        fields: [
          {
            name: "event_key",
            label: X("event"),
            type: "select",
            options: choose(pick("smsEvents", SMS_EVENTS)),
          },
          {
            name: "language",
            label: X("language"),
            type: "select",
            options: pick("languages", ["en", "ml"]),
          },
          { name: "dlt_template_id", label: X("dlt"), inputmode: "numeric", max: 30 },
          { name: "body", label: X("body"), hint: X("bodyHint"), type: "area", max: 640 },
          once(),
        ],
      },
      ...(list.length
        ? [
            {
              id: "switch_template",
              action: "switch_template",
              org: null,
              title: X("switch"),
              submit: t("console.save"),
              fields: [
                {
                  name: "template_id",
                  label: X("which"),
                  type: "select",
                  options: choose(list.map((x) => [text(x.id), label(x)])),
                },
                {
                  name: "is_active",
                  label: t("console.home.status"),
                  type: "select",
                  options: [
                    ["true", t("console.on")],
                    ["false", t("console.off")],
                  ],
                },
              ],
              values: (v) => ({ ...v, is_active: flag(v.is_active) }),
            } satisfies FormSpec,
          ]
        : []),
    ],
  };
};

type Group = Parameters<typeof word>[0];
/** The log details whose value is a word of the language file, with the list it is in. */
const VALUE_WORDS: Record<string, Group> = {
  do: "help",
  module_key: "modules",
  status: "status",
  step: "steps",
  scope: "scopes",
  state: "override",
  reason: "endReasons",
  event_key: "smsEvents",
  language: "languages",
  direction: "direction",
  billing_cycle: "cycle",
  sign_in_method: "methods",
};

/** One saved detail of a log row, in words. */
function detail(key: string, value: unknown): string {
  if (value === null) return t("console.notSet");
  if (typeof value === "object")
    // The modules of a plan: only those that were changed.
    return Object.entries(value)
      .map(([k, on]) => `${word("modules", k)}: ${t(on ? "console.on" : "console.off")}`)
      .join(", ");
  const s = text(value);
  if (Object.hasOwn(VALUE_WORDS, key)) return word(VALUE_WORDS[key]!, s);
  if (s === "true" || s === "false") return t(s === "true" ? "console.yes" : "console.no");
  return /^\d{4}-\d{2}-\d{2}$/.test(s) ? dayText(s)! : s;
}

/** The saved details of a log row, in words. Keys come from the database's own short list. */
const details = (d: Row): string =>
  Object.entries(d)
    .map(([k, v]) => `${word("details", k)}: ${detail(k, v)}`)
    .join(". ");

const activity: Loader = async ({ visitor, query }) => {
  const d = await read(visitor, "activity", { page: (query.get("page") ?? "1").slice(0, 5) });
  if (d.status !== "open") return { title: "", data: d };
  const A = (k: string) => t(`console.log.${k}`);
  return {
    title: A("title"),
    data: d,
    top: html`<p>${A("intro")}</p>
      ${table(
        ["when", "who", "what", "company", "details", "ip", "device"].map(A),
        rowsOf(d.entries).map(
          (e) =>
            html`<tr>
              <td>${moment(e.at)}</td>
              <td>${orNull(e.who) ?? A("nobody")}</td>
              <td>
                ${word("actions", text(e.action).replace(/^(console|platform)\./, ""))}${e.about ? html`<br />${t("console.log.about", { name: text(e.about) })}` : null}
              </td>
              <td>${orNull(e.company)}</td>
              <td class="long">${details(e.details as unknown as Row)}</td>
              <td>${orNull(e.ip)}</td>
              <td>${orNull(e.device)}</td>
            </tr>`,
        ),
        t("console.none"),
        A("title"),
      )}${pager(d, "/activity", query)}`,
  };
};

const admins: Loader = async ({ visitor }) => {
  const d = await read(visitor, "admins");
  if (d.status !== "open") return { title: "", data: d };
  const others = rowsOf(d.admins);
  const M = (k: string, v?: Record<string, string | number>) => t(`console.admins.${k}`, v);
  const forms: FormSpec[] = [
    {
      id: "codes_new",
      action: "codes_new",
      org: null,
      title: M("codes"),
      intro: M("codesLeft", { n: Number(d.codes_left) }),
      submit: M("newCodes"),
      fields: [],
      run: async () => {
        const codes = newBackupCodes();
        const out = await auth(visitor, "codes_new", {
          codes: codes.map((c) => hash(normaliseCode(c))),
        });
        return { ...out, codes };
      },
      result: (o) => codesOnce(o.codes as string[], "/admins/codes-saved"),
    },
  ];
  if (d.codes_waiting)
    // Made, but not switched on within 5 minutes of the last second step.
    forms.unshift({
      id: "codes_saved",
      action: "codes_saved",
      org: null,
      title: M("codesWaiting"),
      intro: M("codesWaitingHint"),
      submit: t("console.codes.saved"),
      fields: [],
      run: () => auth(visitor, "codes_saved"),
    });
  if (others.length)
    forms.push({
      id: "reset_admin",
      action: "reset_admin",
      org: null,
      title: M("reset"),
      intro: M("resetHint"),
      submit: M("reset"),
      fields: [
        {
          name: "admin",
          label: M("who"),
          type: "select",
          options: choose(others.map((a) => [text(a.id), text(a.name)])),
        },
        reason(),
      ],
    });
  return {
    title: M("title"),
    data: d,
    top: html`<p>${M("intro")}</p>
      ${table(
        [M("name")],
        others.map(
          (a) =>
            html`<tr>
              <td>${text(a.name)}</td>
            </tr>`,
        ),
        M("onlyYou"),
        M("title"),
      )}`,
    forms,
  };
};

/** Ten backup codes, shown once, with Copy, Download and the button that puts them in use. */
export const codesOnce = (codes: string[], save: string): Html =>
  html`<div class="say" role="status">
    <p>${t("console.codes.intro")}</p>
    <pre id="codes">${codes.join("\n")}</pre>
    ${copy(codes.join("\n"), t("console.codes.what"))}<button
      type="button"
      data-save="${codes.join("\n")}"
      data-name="backup-codes.txt"
    >
      ${t("console.codes.download")}
    </button>
    <form method="post" action="${save}"><button>${t("console.codes.saved")}</button></form>
  </div>`;

/** Every signed-in page. "*" stands for an Organisation ID or a plan's key. */
export const PAGES: Record<string, Loader> = {
  "": home,
  "new-company": newCompany,
  support,
  plans,
  "plans/*": onePlan,
  "sms-texts": smsTexts,
  activity,
  admins,
  "company/*": overview,
  "company/*/plan": plan,
  "company/*/term": terms,
  "company/*/payments": payments,
  "company/*/state": state,
  "company/*/remove": remove,
  "company/*/sms": sms,
  "company/*/settings": settings,
};

/** The page behind a path, and the part that "*" stood for. */
export function findPage(path: string[]): { load: Loader; part: string } | null {
  const key = path.join("/");
  if (Object.hasOwn(PAGES, key) && !key.includes("*")) return { load: PAGES[key]!, part: "" };
  const [first, part = "", ...rest] = path;
  const ok =
    first === "company"
      ? /^[1-9]\d{9}$/.test(part)
      : first === "plans" && /^[a-z][a-z0-9_]{1,29}$/.test(part);
  const load = ok ? PAGES[[first, "*", ...rest].join("/")] : undefined;
  return load ? { load, part } : null;
}
