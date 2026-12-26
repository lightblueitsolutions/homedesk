"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { Download, LogOut } from "lucide-react";
import { ActionButton, Button, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { takeKey } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import { PasswordInput } from "@/modules/access/ui/PasswordInput";
import { errorKey, postJson } from "@/modules/access/ui/post";
import { isBeingMade, type CompanyDownload, type CompanyDownloads } from "../model";
import "./export.css";

const URL = "/api/export/company";
const LOOK_AGAIN_MS = 5_000;
const says = (group: "errors" | "failures", key: string, other: string) => {
  const path = `companyExport.${group}.${key}`;
  const text = t(path as "companyExport.title");
  return text === path ? t(`companyExport.${group}.${other}` as "companyExport.title") : text;
};

/**
 * The full download for a Super Admin, and (for a company scheduled for removal) the only screen
 * left. The latest download is on top; the way to ask for one is below it.
 */
export function ExportScreen({
  removal,
  emailReady,
  first,
}: {
  removal: boolean;
  emailReady: boolean;
  first: CompanyDownloads;
}) {
  const [state, setState] = useState(first);
  const [asking, setAsking] = useState(false);
  const latest = state.downloads[0];
  const making = isBeingMade(latest);

  async function load() {
    const res = await fetch(URL, { cache: "no-store" }).catch(() => null);
    if (res?.ok) setState((await res.json()) as CompanyDownloads);
  }
  useEffect(() => {
    if (!making) return;
    const timer = setInterval(() => void load(), LOOK_AGAIN_MS);
    return () => clearInterval(timer);
  }, [making]);

  async function signOut() {
    await postJson("/api/auth/sign-out", { reason: "signed_out" });
    window.location.replace("/sign-in?reason=signed_out");
  }

  const ready = latest?.status === "ready";
  return (
    <div className="auth-form">
      {removal ? <p className="auth-note">{t("companyExport.removalNotice")}</p> : null}
      <p className="auth-help">{t("companyExport.intro")}</p>
      <p className="auth-help">{t("companyExport.notIn")}</p>
      {making ? <Making d={latest!} /> : null}
      {ready ? <Ready d={latest} reload={load} /> : null}
      {latest?.status === "failed" ? (
        <p className="auth-error" role="alert">
          {says("failures", latest.error ?? "failed", "failed")}
        </p>
      ) : null}
      {latest?.status === "expired" ? (
        <p className="auth-note">{t("companyExport.ended")}</p>
      ) : null}
      {making ? null : ready && !asking ? (
        <Button variant="secondary" onClick={() => setAsking(true)}>
          {t("companyExport.again")}
        </Button>
      ) : (
        <Ask
          mayCode={emailReady && state.has_email}
          mayPassword={state.has_password}
          asked={() => {
            setAsking(false);
            return load();
          }}
        />
      )}
      {removal ? (
        <Button variant="ghost" icon={<LogOut size={18} />} onClick={signOut}>
          {t("companyExport.signOut")}
        </Button>
      ) : (
        <Link href="/settings/subscription" className="hd-btn hd-btn--ghost">
          {t("companyExport.back")}
        </Link>
      )}
    </div>
  );
}

function Making({ d }: { d: CompanyDownload }) {
  const f = useFormats();
  return (
    <section className="ex-state" aria-label={t("companyExport.making")}>
      <h2 className="ex-title">{t("companyExport.making")}</h2>
      <p role="status">
        {d.files === null
          ? t("companyExport.copying")
          : t("companyExport.progress", {
              zips: d.parts.length,
              done: f.count(d.files_done ?? 0),
              files: f.count(d.files),
            })}
      </p>
      <p className="auth-help">{t("companyExport.leave")}</p>
    </section>
  );
}

function Ready({ d, reload }: { d: CompanyDownload; reload: () => Promise<void> }) {
  const f = useFormats();
  const [error, setError] = useState<string | null>(null);

  async function open(part: number) {
    setError(null);
    const body = { action: "open", id: d.id, part };
    const one = takeKey("company-download:open", body);
    const res = await postJson(URL, { ...body, requestKey: one.key });
    one.answered({ status: res.status, error: res.data.error });
    if (res.ok && typeof res.data.url === "string") return window.location.assign(res.data.url);
    setError(says("errors", errorKey(res.data), "unavailable"));
    await reload();
  }

  return (
    <section className="ex-state" aria-label={t("companyExport.ready")}>
      <h2 className="ex-title">{t("companyExport.ready")}</h2>
      <p role="status">
        {t("companyExport.readyText", {
          rows: f.count(d.rows ?? 0),
          files: f.count(d.files ?? 0),
          zips: d.parts.length,
          time: d.expires_at ? f.dateTime(d.expires_at) : "",
        })}
      </p>
      {d.parts.length > 1 ? <p className="auth-help">{t("companyExport.many")}</p> : null}
      {d.missing ? (
        <p className="auth-note">{t("companyExport.missing", { count: d.missing })}</p>
      ) : null}
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      <ol className="ex-zips">
        {d.parts.map((p) => (
          <li key={p.no} className="ex-zip">
            <span>
              {t("companyExport.zipName", { n: p.no, of: d.parts.length })}
              <span className="ex-size">
                {t("companyExport.size", { mb: f.count(Math.max(1, Math.round(p.bytes / 1e6))) })}
              </span>
            </span>
            <ActionButton
              doneLabel={false}
              busyLabel={t("companyExport.opening")}
              icon={<Download size={16} aria-hidden="true" />}
              aria-label={t("companyExport.get", { n: p.no })}
              onAction={() => open(p.no)}
            >
              {t("companyExport.getShort")}
            </ActionButton>
          </li>
        ))}
      </ol>
    </section>
  );
}

/** The password again, or a code from an email: a page left open is not enough. */
function Ask({
  mayCode,
  mayPassword,
  asked,
}: {
  mayCode: boolean;
  mayPassword: boolean;
  asked: () => Promise<void>;
}) {
  const [way, setWay] = useState<"password" | "code">(
    mayPassword || !mayCode ? "password" : "code",
  );
  const [password, setPassword] = useState("");
  const [code, setCode] = useState("");
  const [sentTo, setSentTo] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<"ask" | "code" | null>(null);

  async function call(what: "ask" | "code", body: Record<string, unknown>) {
    setBusy(what);
    setError(null);
    const one = takeKey("company-download", body);
    const res = await postJson(URL, { ...body, requestKey: one.key });
    one.answered({ status: res.status, error: res.data.error });
    setBusy(null);
    const outcome = res.ok ? String(res.data.outcome ?? "unavailable") : errorKey(res.data);
    // Both end this sign-in; the sign-in page tells what to do next.
    if (outcome === "locked" || res.status === 401) window.location.replace("/sign-in");
    if (outcome !== "ok" && outcome !== "sent") setError(says("errors", outcome, "unavailable"));
    return { outcome, data: res.data };
  }
  async function sendCode() {
    setWay("code");
    const { outcome, data } = await call("code", { action: "send_code" });
    if (outcome === "sent") {
      setSentTo(String(data.email ?? ""));
      setCode("");
    }
  }
  async function ask() {
    const { outcome } = await call("ask", {
      action: "ask",
      ...(way === "code" ? { code } : { password }),
    });
    setPassword("");
    setCode("");
    if (outcome === "ok" || outcome === "already_making") await asked();
  }

  const filled = way === "code" ? code.length === 6 : password.length > 0;
  return (
    <form
      className="ex-ask"
      onSubmit={(e) => {
        e.preventDefault();
        if (filled && !busy) void ask();
      }}
    >
      <p className="auth-help">{t("companyExport.care")}</p>
      <p className="auth-help">{t("companyExport.prove")}</p>
      {way === "code" ? (
        <>
          {sentTo ? (
            <p className="auth-note" role="status">
              {t("companyExport.codeSent", { email: sentTo })}
            </p>
          ) : null}
          <Field label={t("access.code.otpLabel")} id="export-code">
            <Input
              id="export-code"
              value={code}
              inputMode="numeric"
              autoComplete="one-time-code"
              maxLength={6}
              mono
              onChange={(e) => setCode(e.target.value.replace(/\D/g, "").slice(0, 6))}
            />
          </Field>
        </>
      ) : (
        <Field label={t("companyExport.password")} id="export-password">
          <PasswordInput
            id="export-password"
            value={password}
            onChange={setPassword}
            autoComplete="current-password"
            invalid={error !== null}
          />
        </Field>
      )}
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      <ActionButton
        type="submit"
        variant="primary"
        doneLabel={false}
        busy={busy === "ask"}
        busyLabel={t("companyExport.asking")}
        disabled={!filled || busy !== null}
      >
        {t("companyExport.ask")}
      </ActionButton>
      {mayCode ? (
        <Button variant="ghost" disabled={busy !== null} onClick={() => void sendCode()}>
          {t(sentTo && way === "code" ? "companyExport.resend" : "companyExport.useCode")}
        </Button>
      ) : null}
      {way === "code" && mayPassword ? (
        <Button variant="ghost" disabled={busy !== null} onClick={() => setWay("password")}>
          {t("companyExport.usePassword")}
        </Button>
      ) : null}
    </form>
  );
}
