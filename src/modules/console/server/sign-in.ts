import "server-only";
import type { NextRequest } from "next/server";
import { seal, sealSecret, unseal } from "@/core/auth/seal";
import { groupKey, newTotpSecret, otpauthUri, verifyTotp } from "@/core/auth/totp";
import { passwordChecks } from "@/core/auth/throttle";
import { qrPath } from "@/modules/jobs/lib/qr";
import type { Field } from "../forms";
import { html, raw, type Html } from "../html";
import { newBackupCodes, normaliseCode } from "../model";
import { errorText, field, page, say } from "../view";
import { t } from "../words";
import {
  auth,
  DoorClosed,
  hash,
  newToken,
  SESSION_COOKIE,
  SETUP_COOKIE,
  visitorOf,
  type Visitor,
} from "./door";
import { sendSignInCode } from "./emails";
import { cut, dropCookie, emailsAfter, go, setCookie, typedIn, underLimit } from "./http";
import { codesOnce } from "./pages";

// Signing in to the console (standard 8.1 §24.4): email + Product ID + password, then the
// authenticator code, then the emailed code. Every wrong part says the same words. There is no
// reset link, no "remember me" and no other way in.

type Run = (request: NextRequest) => Promise<Response>;

const T = (k: string, v?: Record<string, string | number>) => t(`console.signIn.${k}`, v);
const button = (label: string): Html => html`<button>${label}</button>`;
const post = (action: string, body: Html): Html =>
  html`<form method="post" action="${action}">${body}</form>`;
const wrong = () => errorText("details");

function firstPage(o: { say?: string | null; email?: string; status?: number } = {}): Response {
  const boxes: Field[] = [
    { name: "email", label: T("email"), type: "email", autocomplete: "username", max: 254 },
    { name: "product_id", label: t("console.productId"), max: 40 },
    {
      name: "password",
      label: T("password"),
      type: "password",
      autocomplete: "current-password",
      max: 200,
    },
  ];
  return page({
    title: T("title"),
    status: o.status ?? 200,
    body: html`${say(o.say)}${post(
      "/sign-in",
      html`${boxes.map((f) => field(f, `in-${f.name}`, f.name === "email" ? o.email : undefined))}${button(T("next"))}`,
    )}`,
  });
}

function codePage(kind: "app" | "email", message: string | null, status = 200): Response {
  const box: Field = {
    name: "code",
    label: T(`${kind}Label`),
    hint: T(`${kind}Hint`),
    autocomplete: "one-time-code",
    max: 20,
    ...(kind === "email" ? { inputmode: "numeric" as const } : {}),
  };
  return page({
    title: T(`${kind}Title`),
    status,
    body: html`${say(message)}${post(
      kind === "app" ? "/sign-in/app" : "/sign-in/code",
      html`${field(box, "in-code")}${button(T(kind === "app" ? "next" : "finish"))}`,
    )}${kind === "email" ? post("/sign-in/resend", button(T("resend"))) : null}${post("/sign-out", button(T("startAgain")))}`,
  });
}

/** Where this browser is in the sign-in, as a path. */
const PLACE: Record<string, string> = { app: "/sign-in/app", email: "/sign-in/code", open: "/" };
const placeOf = async (v: Visitor) =>
  v.token ? (PLACE[(await auth(v, "session")).status ?? ""] ?? null) : null;

/** The answer after a wrong code: the same screen, or the first one when the sign-in was locked. */
const afterWrong = async (v: Visitor, kind: "app" | "email") =>
  (await placeOf(v)) === (kind === "app" ? PLACE.app : PLACE.email)
    ? codePage(kind, wrong(), 401)
    : go("/sign-in?again=1", dropCookie(SESSION_COOKIE));

/** What to send for a typed authenticator or backup code; the app code is checked here. */
async function codeArgs(v: Visitor, typed: string): Promise<Record<string, unknown> | null> {
  const known = await auth(v, "secret");
  if (known.outcome !== "ok") return null;
  const key = sealSecret();
  const secret = key ? unseal(String(known.secret_enc), key) : null;
  if (!secret) throw new DoorClosed();
  const code = normaliseCode(typed);
  return {
    totp_step: verifyTotp(secret, code, Date.now(), Number(known.last_step)),
    code_hash: /^[a-z0-9]{10}$/.test(code) ? hash(code) : null,
  };
}

/** The brake in front of the database. A try it stops is still counted for Console activity. */
async function mayTry(v: Visitor, step: string): Promise<boolean> {
  if (underLimit(v.ip)) return true;
  await auth(v, "refused", { step }).catch(() => null);
  return false;
}

/** A fresh second step on an open session, for the next 5 minutes of changes. */
export async function secondStep(v: Visitor, typed: string): Promise<boolean> {
  if (!(await mayTry(v, "second_step"))) return false;
  const args = await codeArgs(v, typed);
  return args !== null && (await auth(v, "second_step", args)).outcome === "ok";
}

const signIn: Run = async (request) => {
  const visitor = visitorOf(request);
  const typed = await typedIn(request);
  const email = cut(typed.email ?? "", 254);
  const refuse = () => firstPage({ say: wrong(), email, status: 401 });
  if (!(await mayTry(visitor, "first"))) return refuse();
  const token = newToken();
  const out = await passwordChecks.run(() =>
    auth({ ...visitor, token: null }, "sign_in", {
      email,
      password: typed.password ?? "",
      // Exactly as typed: capitals and small letters matter (§24.3).
      product_hash: hash(typed.product_id ?? ""),
      new_hash: hash(token),
    }),
  );
  // Too many checks were waiting already, so the database never saw this one.
  if (!out) await auth(visitor, "refused", { step: "first" });
  if (out?.outcome === "ok") return go("/sign-in/app", setCookie(SESSION_COOKIE, token));
  emailsAfter(request);
  return refuse();
};

const appCode: Run = async (request) => {
  const visitor = visitorOf(request);
  const typed = await typedIn(request);
  if ((await placeOf(visitor)) !== PLACE.app) return go("/sign-in");
  if (!(await mayTry(visitor, "authenticator"))) return codePage("app", wrong(), 401);
  const args = await codeArgs(visitor, typed.code ?? "");
  const token = newToken();
  const out = args ? await auth(visitor, "second_step", { ...args, new_hash: hash(token) }) : null;
  emailsAfter(request);
  if (out?.outcome !== "ok") return afterWrong(visitor, "app");
  // Not made at all: 3 codes in 5 minutes is the most (§5.4).
  const made = out.sent === true;
  const sent = made && (await sendSignInCode(String(out.email), String(out.code)));
  const note = sent ? "" : made ? "?sent=no" : "?sent=wait";
  return go(`/sign-in/code${note}`, setCookie(SESSION_COOKIE, token));
};

const emailCode: Run = async (request) => {
  const visitor = visitorOf(request);
  const typed = await typedIn(request);
  if ((await placeOf(visitor)) !== PLACE.email) return go("/sign-in");
  if (!(await mayTry(visitor, "email_code"))) return codePage("email", wrong(), 401);
  const token = newToken();
  const out = await auth(visitor, "email_code", {
    code: normaliseCode(typed.code ?? ""),
    new_hash: hash(token),
  });
  if (out.outcome === "ok") return go("/", setCookie(SESSION_COOKIE, token));
  emailsAfter(request);
  return afterWrong(visitor, "email");
};

const resend: Run = async (request) => {
  const visitor = visitorOf(request);
  if ((await placeOf(visitor)) !== PLACE.email) return go("/sign-in");
  const out = await auth(visitor, "resend");
  if (out.outcome === "wait") return go("/sign-in/code?sent=wait");
  const sent = out.outcome === "ok" && (await sendSignInCode(String(out.email), String(out.code)));
  return go(`/sign-in/code?sent=${sent ? "new" : "no"}`);
};

/** Shows a step only to a browser that is at that step; everyone else goes where they belong. */
const stepPage =
  (place: string, show: (request: NextRequest) => Response): Run =>
  async (request) => {
    const at = await placeOf(visitorOf(request));
    return at === place ? show(request) : go(at ?? "/sign-in");
  };

// ---------------------------------------------------------------------------
// Set-up by the emailed link: password, authenticator and backup codes. It never signs anyone in.
// ---------------------------------------------------------------------------
const U = (k: string) => t(`console.setUp.${k}`);
const deadLink = () => page({ title: U("title"), status: 410, body: html`<p>${U("dead")}</p>` });

async function setUpPage(request: NextRequest, message: string | null): Promise<Response> {
  const visitor = visitorOf(request, SETUP_COOKIE);
  const key = sealSecret();
  if (!key) throw new DoorClosed();
  if (!visitor.token) return deadLink();
  const out = await auth(visitor, "setup_open");
  const secret = out.outcome === "ok" ? unseal(String(out.secret_enc), key) : null;
  if (!secret) return deadLink();
  const qr = qrPath(otpauthUri(secret, U("account"), U("issuer")));
  const boxes: Field[] = [
    {
      name: "password",
      label: U("password"),
      hint: U("passwordHint"),
      type: "password",
      autocomplete: "new-password",
      max: 72,
    },
    {
      name: "code",
      label: U("code"),
      hint: U("codeHint"),
      inputmode: "numeric",
      autocomplete: "one-time-code",
      max: 10,
    },
  ];
  return page({
    title: U("title"),
    status: message ? 422 : 200,
    body: html`${say(message)}
      <h2>${U("scan")}</h2>
      <p>${U("scanHint")}</p>
      <svg
        class="qr"
        role="img"
        aria-label="${U("qr")}"
        width="240"
        height="240"
        viewBox="-4 -4 ${qr.size + 8} ${qr.size + 8}"
        shape-rendering="crispEdges"
      >
        <path d="${raw(qr.d)}" />
      </svg>
      <p>${U("byHand")} <code>${groupKey(secret)}</code></p>
      ${post("/set-up/details", html`${boxes.map((f) => field(f, `up-${f.name}`))}${button(U("save"))}`)}`,
  });
}

const setUpSave: Run = async (request) => {
  const visitor = visitorOf(request, SETUP_COOKIE);
  const typed = await typedIn(request);
  const key = sealSecret();
  if (!key) throw new DoorClosed();
  if (!visitor.token) return deadLink();
  if (!underLimit(visitor.ip)) return setUpPage(request, errorText("code"));
  const open = await auth(visitor, "setup_open");
  const secret = open.outcome === "ok" ? unseal(String(open.secret_enc), key) : null;
  if (!secret) return deadLink();
  const codes = newBackupCodes();
  const out = await auth(visitor, "setup_save", {
    password: typed.password ?? "",
    totp_step: verifyTotp(secret, normaliseCode(typed.code ?? ""), Date.now()),
    codes: codes.map((c) => hash(normaliseCode(c))),
  });
  if (out.outcome === "no") return deadLink();
  if (out.outcome !== "ok") return setUpPage(request, errorText(out.outcome));
  return page({ title: U("codesTitle"), body: codesOnce(codes, "/set-up/finish") });
};

const setUpFinish: Run = async (request) => {
  const out = await auth(visitorOf(request, SETUP_COOKIE), "setup_finish");
  return out.outcome === "ok" ? go("/sign-in?ready=1", dropCookie(SETUP_COOKIE)) : deadLink();
};

const notHere: Run = async () => go("/sign-in");

/** The pages for people who are not signed in yet, and Sign out. */
export const SIGN_IN_PAGES: Record<string, { get: Run; post: Run }> = {
  "sign-in": {
    get: async (request) => {
      const at = await placeOf(visitorOf(request));
      if (at === "/") return go("/");
      const q = request.nextUrl.searchParams;
      const why = q.get("ended") ?? "";
      return firstPage({
        say: q.has("again")
          ? wrong()
          : q.has("ready")
            ? U("ready")
            : ["idle", "too_long", "signed_out"].includes(why)
              ? T(
                  `ended.${why === "too_long" ? "tooLong" : why === "signed_out" ? "signedOut" : "idle"}`,
                )
              : null,
      });
    },
    post: signIn,
  },
  "sign-in/ended": {
    // The database says why, once, and writes it in the activity log.
    get: async (request) => {
      const v = visitorOf(request);
      const s = v.token ? await auth(v, "session") : {};
      const at = PLACE[s.status ?? ""];
      if (at) return go(at);
      const why = s.status === "ended" ? `?ended=${String(s.reason)}` : "";
      return go(`/sign-in${why}`, dropCookie(SESSION_COOKIE));
    },
    post: notHere,
  },
  "sign-in/app": { get: stepPage(PLACE.app!, () => codePage("app", null)), post: appCode },
  "sign-in/code": {
    get: stepPage(PLACE.email!, (request) => {
      const sent = request.nextUrl.searchParams.get("sent") ?? "";
      return codePage("email", ["no", "new", "wait"].includes(sent) ? T(`sent.${sent}`) : null);
    }),
    post: emailCode,
  },
  "sign-in/resend": { get: notHere, post: resend },
  "sign-out": {
    get: notHere,
    post: async (request) => {
      const v = visitorOf(request);
      if (v.token) await auth(v, "sign_out");
      return go("/sign-in?ended=signed_out", dropCookie(SESSION_COOKIE));
    },
  },
  "set-up": {
    // The link's secret part is behind the "#": browsers never send that, so no log can hold it.
    get: async () =>
      page({
        title: U("title"),
        body: html`<p>${U("intro")}</p>
          <noscript><p>${U("noScript")}</p></noscript>${post(
            "/set-up",
            html`<input type="hidden" name="token" id="from-link" value="" />${button(U("start"))}`,
          )}`,
      }),
    post: async (request) => {
      // Start uses the link up. From here on only this browser goes on, with a token of its own.
      const link = (await typedIn(request)).token ?? "";
      const key = sealSecret();
      if (!key) throw new DoorClosed();
      const visitor = visitorOf(request, SETUP_COOKIE);
      if (!underLimit(visitor.ip)) throw new DoorClosed();
      const token = newToken();
      const out = await auth({ ...visitor, token: link }, "setup_start", {
        new_hash: hash(token),
        secret_enc: seal(newTotpSecret(), key),
        held_hash: visitor.token ? hash(visitor.token) : null,
      });
      if (out.outcome === "ok") return go("/set-up/details", setCookie(SETUP_COOKIE, token));
      // This browser pressed Start on this very link before: it goes on where it was. Any other dead
      // link has its own page, so a newer link opened in the same window starts afresh.
      return go(out.outcome === "started" ? "/set-up/details" : "/set-up/used");
    },
  },
  "set-up/used": { get: async () => deadLink(), post: notHere },
  "set-up/details": { get: (request) => setUpPage(request, null), post: setUpSave },
  "set-up/finish": { get: notHere, post: setUpFinish },
  "admins/codes-saved": {
    get: notHere,
    post: async (request) => {
      const out = await auth(visitorOf(request), "codes_saved");
      return go(out.outcome === "ok" ? "/admins?done=saved" : "/admins");
    },
  },
};
