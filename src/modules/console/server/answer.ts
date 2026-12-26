import "server-only";
import type { NextRequest } from "next/server";
import { consoleNotFound, consoleText, isConsoleHost } from "@/core/auth/console-address";
import { siteOrigin } from "@/core/auth/request";
import type { FormSpec, Typed } from "../forms";
import { html, type Html } from "../html";
import { companyOrigin } from "../model";
import { errorText, form, page, say } from "../view";
import { t } from "../words";
import { act, visitorOf, type Out, type Visitor } from "./door";
import { emailsAfter, go, typedIn } from "./http";
import { findPage, type Ask, type Loaded } from "./pages";
import { secondStep, SIGN_IN_PAGES } from "./sign-in";

// The console's one way in: which address, which page, which form. Every page and every save asks
// the database whether this browser's console session is open (standard 8.1 §24.5).

/** Forms are taken only from the console's own pages. */
function ownForm(request: NextRequest): boolean {
  const site = request.headers.get("sec-fetch-site");
  if (site) return site === "same-origin";
  const origin = request.headers.get("origin");
  try {
    return origin !== null && new URL(origin).host === request.headers.get("host");
  } catch {
    return false;
  }
}

export async function answerConsole(request: NextRequest, path: string[]): Promise<Response> {
  if (!isConsoleHost(request.headers.get("host")) || process.env.VERCEL_ENV === "preview")
    return consoleNotFound();
  const key = path.join("/");
  const post = request.method === "POST";
  if (key === "robots.txt" && !post) return consoleText("User-agent: *\nDisallow: /\n", 200);
  const step = Object.hasOwn(SIGN_IN_PAGES, key) ? SIGN_IN_PAGES[key]! : null;
  const found = findPage(path);
  const run = step ? (post ? step.post : step.get) : null;
  if (!run && !found) return consoleNotFound();
  if (post && !ownForm(request)) return consoleText(t("console.errors.otherSite"), 403);
  try {
    if (run) return await run(request);
    return await signedInPage(request, found!, `/${key}`);
  } catch (e) {
    // Only the kind of fault is written down: its words could hold what was typed.
    const kind = e instanceof Error ? e.constructor.name : typeof e;
    console.error(JSON.stringify({ event: "console.page.failed", kind }));
    return page({
      title: t("console.fault.title"),
      status: 503,
      body: html`<p>${t("console.fault.text")}</p>`,
    });
  }
}

async function signedInPage(
  request: NextRequest,
  found: NonNullable<ReturnType<typeof findPage>>,
  path: string,
): Promise<Response> {
  const visitor = visitorOf(request);
  if (!visitor.token) return go("/sign-in");
  const ask: Ask = {
    visitor,
    query: request.nextUrl.searchParams,
    site: companyOrigin(process.env.NEXT_PUBLIC_SITE_URL, siteOrigin(request)),
  };
  const loaded = await found.load(ask, found.part);
  if (!loaded) return consoleNotFound();
  if (loaded.data.status !== "open") return go("/sign-in/ended");
  if (request.method !== "POST") return show(loaded, { done: ask.query.get("done") });

  const typed = await typedIn(request);
  const spec = loaded.forms?.find((f) => f.id === typed.form);
  if (!spec) return show(loaded, { error: errorText("invalid") });
  const fail = (outcome: string | undefined, fresh?: boolean) =>
    show(loaded, { form: spec.id, typed, error: errorText(outcome), fresh });

  // A fresh second step first (§24.4). The database checks its age again for the action itself.
  let fresh = loaded.data.fresh === true;
  if (!fresh) {
    const ok = await secondStep(visitor, typed.second_step ?? "");
    emailsAfter(request);
    if (!ok) return fail("details");
    fresh = true;
  }
  const out = await save(visitor, spec, typed);
  if (out.outcome === "signed_out") return go("/sign-in/ended");
  if (out.outcome !== "ok") return fail(out.outcome, out.outcome === "second_step" ? false : fresh);
  if (spec.action === "reset_admin") emailsAfter(request);
  const once = spec.result?.(out, typed);
  if (once) return show(loaded, { once, fresh });
  return go(`${spec.next?.(typed) ?? path}?done=${spec.done?.(out) ?? "saved"}`);
}

async function save(visitor: Visitor, spec: FormSpec, typed: Typed): Promise<Out> {
  if (spec.run) return spec.run();
  // Only the boxes this form has, never anything else a request brings along.
  const own = Object.fromEntries(spec.fields.map((f) => [f.name, (typed[f.name] ?? "").trim()]));
  const missing = spec.fields.some((f) => !f.optional && own[f.name] === "");
  if (missing) return { outcome: "missing" };
  const values = spec.values ? spec.values(own) : own;
  if ("problem" in values) return { outcome: String(values.problem) };
  return act(
    visitor,
    spec.action,
    typeof spec.org === "function" ? spec.org(own) : spec.org,
    values,
  );
}

function show(
  loaded: Loaded,
  o: {
    form?: string;
    typed?: Typed;
    error?: string;
    done?: string | null;
    once?: Html;
    fresh?: boolean | undefined;
  },
): Response {
  const fresh = o.fresh ?? loaded.data.fresh === true;
  const done = ["saved", "planNow", "planLater", "planKept"].includes(o.done ?? "")
    ? t(`console.done.${o.done}`)
    : null;
  return page({
    title: loaded.title,
    productId: String(loaded.data.product_id),
    status: o.error ? 422 : 200,
    body: html`${say(done)}${o.form ? null : say(o.error)}${o.once}${loaded.top}${
      // After a one-time link only the link is shown: the filled form would invite a second one.
      o.once
        ? null
        : loaded.forms
            ?.filter((f) => !f.unseen)
            .map((f) =>
              form(f, {
                fresh,
                ...(o.form === f.id ? { typed: o.typed ?? {}, error: o.error ?? null } : {}),
              }),
            )
    }${loaded.bottom}`,
  });
}
