"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { createClient } from "@supabase/supabase-js";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Button, Input, SavedSignal, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  STAFF_DOC_ACCEPT,
  byUrgency,
  expiryTone,
  fileProblem,
  type DocumentType,
  type DocumentView,
  type StaffDocErrorKey,
  type StaffDocResult,
  type StaffDocument,
} from "../model";
import type { StaffDocTicket } from "../server/actions";
import "./staff-documents.css";

export interface StaffDocActions {
  prepare: (input: unknown) => Promise<StaffDocResult<StaffDocTicket>>;
  abandon: (documentId: unknown) => Promise<StaffDocResult>;
  update: (input: unknown) => Promise<StaffDocResult>;
  remove: (input: unknown) => Promise<StaffDocResult>;
  open: (documentId: unknown) => Promise<StaffDocResult<{ url: string }>>;
  views: (documentId: unknown) => Promise<StaffDocResult<DocumentView[]>>;
}

export function DocErrors({ errors }: { errors: StaffDocErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="sdoc-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`staffDocuments.errors.${e}`)}</p>
      ))}
    </div>
  );
}

const formatDate = (iso: string | null) => {
  if (!iso) return t("staffDocuments.list.noExpiry");
  const [y, m, d] = iso.slice(0, 10).split("-").map(Number);
  return new Date(Date.UTC(y!, m! - 1, d!)).toLocaleDateString("en-IN", {
    day: "2-digit",
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  });
};

/** Sends the file straight to the private bucket with the one-time ticket. */
async function sendFile(ticket: StaffDocTicket, file: File): Promise<boolean> {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) return false;
  const storage = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  }).storage;
  const up = await storage
    .from("staff-documents")
    .uploadToSignedUrl(ticket.path, ticket.token, file, { contentType: file.type, upsert: false })
    .catch(() => ({ error: new Error("upload") }));
  return !up.error;
}

/**
 * Add a document: type, number, expiry date and the photo or PDF. Phone-first: one column, big
 * controls, the one main button at the bottom. For one's own documents, staffId is left out.
 */
export function AddDocumentForm({
  types,
  staffId,
  actions,
}: {
  types: DocumentType[];
  staffId?: string;
  actions: WithKey<Pick<StaffDocActions, "prepare" | "abandon">>;
}) {
  const router = useRouter();
  const active = types.filter((x) => x.is_active);
  const [typeId, setTypeId] = useState(active[0]?.id ?? "");
  const [number, setNumber] = useState("");
  const [expiresOn, setExpiresOn] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const [errors, setErrors] = useState<StaffDocErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const [inputKey, setInputKey] = useState(0);

  const submit = async () => {
    setSaved(false);
    if (!file) return setErrors(["file_type_invalid"]);
    const problem = fileProblem(file.type, file.size);
    if (problem) return setErrors([problem]);
    setBusy(true);
    const ticket = await keyed(actions.prepare)({
      staffId,
      typeId,
      number,
      expiresOn,
      mimeType: file.type,
      size: file.size,
    });
    if (!ticket.ok) {
      setBusy(false);
      return setErrors(ticket.errors);
    }
    const sent = await sendFile(ticket.data, file);
    if (!sent) {
      await keyed(actions.abandon)(ticket.data.documentId).catch(() => undefined);
      setBusy(false);
      return setErrors(["upload_failed"]);
    }
    setBusy(false);
    setErrors([]);
    setNumber("");
    setExpiresOn("");
    setFile(null);
    setInputKey((k) => k + 1);
    setSaved(true);
    router.refresh();
  };

  if (!active.length) return <p className="sdoc-muted">{t("staffDocuments.add.noTypes")}</p>;
  return (
    <form
      className="sdoc-form"
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <Field label={t("staffDocuments.fields.type")} required>
        <Select
          value={typeId}
          onChange={(e) => setTypeId(e.target.value)}
          options={active.map((x) => ({ value: x.id, label: x.label }))}
        />
      </Field>
      <Field label={t("staffDocuments.fields.number")} hint={t("staffDocuments.fields.numberHint")}>
        <Input
          value={number}
          maxLength={60}
          autoComplete="off"
          onChange={(e) => setNumber(e.target.value)}
        />
      </Field>
      <Field
        label={t("staffDocuments.fields.expiresOn")}
        hint={t("staffDocuments.fields.expiresHint")}
      >
        <Input type="date" value={expiresOn} onChange={(e) => setExpiresOn(e.target.value)} />
      </Field>
      <Field
        label={t("staffDocuments.fields.file")}
        hint={t("staffDocuments.fields.fileHint")}
        required
      >
        <Input
          key={inputKey}
          type="file"
          accept={STAFF_DOC_ACCEPT}
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
        />
      </Field>
      <DocErrors errors={errors} />
      {saved ? (
        <p className="sdoc-note" role="status">
          {t("staffDocuments.add.saved")}
        </p>
      ) : null}
      {/* The words say more than "Saved", so they stay; the green tick shows too. */}
      <SavedSignal show={saved} quiet />
      <div className="sdoc-form__actions">
        <ActionButton
          busy={busy}
          doneLabel={false}
          type="submit"
          variant="primary"
          size="lg"
          fullWidth
          disabled={!typeId}
        >
          {busy ? t("staffDocuments.add.sending") : t("staffDocuments.add.submit")}
        </ActionButton>
      </div>
    </form>
  );
}

/** One document's row with its actions (the database decides again on each one). */
function DocumentRow({
  doc,
  types,
  showStaff,
  isDesk,
  isOwner,
  actions,
}: {
  doc: StaffDocument;
  types: DocumentType[];
  showStaff: boolean;
  isDesk: boolean;
  isOwner: boolean;
  actions: WithKey<StaffDocActions>;
}) {
  const router = useRouter();
  const [mode, setMode] = useState<"none" | "edit" | "remove" | "views">("none");
  const [errors, setErrors] = useState<StaffDocErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [typeId, setTypeId] = useState(doc.type_id);
  const [number, setNumber] = useState(doc.document_number ?? "");
  const [expiresOn, setExpiresOn] = useState(doc.expires_on ?? "");
  const [reason, setReason] = useState("");
  const [views, setViews] = useState<DocumentView[] | null>(null);

  const run = async (fn: () => Promise<StaffDocResult<unknown>>, after?: () => void) => {
    setBusy(true);
    const r = await fn();
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    after?.();
    router.refresh();
  };

  const open = async () => {
    // A tab opened in the tap itself, so phones do not block it; the link follows once the view
    // is logged.
    const tab = typeof window !== "undefined" ? window.open("", "_blank") : null;
    setBusy(true);
    const r = await keyed(actions.open)(doc.id);
    setBusy(false);
    if (!r.ok) {
      tab?.close();
      return setErrors(r.errors);
    }
    setErrors([]);
    if (tab) {
      tab.opener = null;
      tab.location.href = r.data.url;
    } else window.location.assign(r.data.url);
  };

  const showViews = async () => {
    if (mode === "views") return setMode("none");
    setMode("views");
    const r = await keyed(actions.views)(doc.id);
    if (!r.ok) return setErrors(r.errors);
    setViews(r.data);
  };

  const typeOptions = types
    .filter((x) => x.is_active || x.id === doc.type_id)
    .map((x) => ({ value: x.id, label: x.label }));

  return (
    <li className="sdoc-row">
      <div className="sdoc-row__head">
        <div className="sdoc-row__title">
          <strong>{doc.type_label}</strong>
          {showStaff ? <span className="sdoc-muted">{doc.staff_name}</span> : null}
        </div>
        {doc.is_stored ? (
          <Badge tone={expiryTone(doc.expiry_state)}>
            {t(`staffDocuments.expiry.${doc.expiry_state}`)}
          </Badge>
        ) : (
          <Badge tone="warn">{t("staffDocuments.list.notFinished")}</Badge>
        )}
      </div>
      <dl className="sdoc-facts">
        {isDesk ? (
          <div>
            <dt>{t("staffDocuments.fields.number")}</dt>
            <dd>{doc.document_number ?? "-"}</dd>
          </div>
        ) : null}
        <div>
          <dt>{t("staffDocuments.fields.expiresOn")}</dt>
          <dd>{formatDate(doc.expires_on)}</dd>
        </div>
        <div>
          <dt>{t("staffDocuments.list.added")}</dt>
          <dd>
            {formatDate(doc.added_at)}
            {doc.added_by ? ` · ${doc.added_by}` : ""}
          </dd>
        </div>
        {isDesk && doc.views !== null ? (
          <div>
            <dt>{t("staffDocuments.list.opened")}</dt>
            <dd>{t("staffDocuments.list.openedTimes", { count: doc.views })}</dd>
          </div>
        ) : null}
      </dl>
      <div className="sdoc-row__actions">
        {isDesk && doc.is_stored ? (
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            variant="primary"
            onAction={() => open()}
            disabled={busy}
          >
            {t("staffDocuments.actions.open")}
          </ActionButton>
        ) : null}
        {isDesk && doc.is_stored ? (
          <Button variant="secondary" onClick={() => setMode(mode === "edit" ? "none" : "edit")}>
            {t("staffDocuments.actions.edit")}
          </Button>
        ) : null}
        {isDesk && doc.is_stored ? (
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            variant="ghost"
            onAction={() => showViews()}
          >
            {t("staffDocuments.actions.views")}
          </ActionButton>
        ) : null}
        {isOwner && doc.is_stored ? (
          <Button variant="danger" onClick={() => setMode(mode === "remove" ? "none" : "remove")}>
            {t("staffDocuments.actions.remove")}
          </Button>
        ) : null}
        {!doc.is_stored && doc.is_mine_pending ? (
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            variant="secondary"
            disabled={busy}
            onAction={() => run(() => keyed(actions.abandon)(doc.id))}
          >
            {t("staffDocuments.actions.clear")}
          </ActionButton>
        ) : null}
      </div>
      {mode === "edit" ? (
        <form
          className="sdoc-form"
          onSubmit={(e) => {
            e.preventDefault();
            void run(
              () => keyed(actions.update)({ documentId: doc.id, typeId, number, expiresOn }),
              () => setMode("none"),
            );
          }}
        >
          <Field label={t("staffDocuments.fields.type")} required>
            <Select
              value={typeId}
              onChange={(e) => setTypeId(e.target.value)}
              options={typeOptions}
            />
          </Field>
          <Field label={t("staffDocuments.fields.number")}>
            <Input value={number} maxLength={60} onChange={(e) => setNumber(e.target.value)} />
          </Field>
          <Field label={t("staffDocuments.fields.expiresOn")}>
            <Input type="date" value={expiresOn} onChange={(e) => setExpiresOn(e.target.value)} />
          </Field>
          <div className="sdoc-form__actions">
            <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
              {t("staffDocuments.actions.save")}
            </ActionButton>
          </div>
        </form>
      ) : null}
      {mode === "remove" ? (
        <form
          className="sdoc-form"
          onSubmit={(e) => {
            e.preventDefault();
            void run(
              () => keyed(actions.remove)({ documentId: doc.id, reason }),
              () => setMode("none"),
            );
          }}
        >
          <p className="sdoc-muted">{t("staffDocuments.remove.hint")}</p>
          <Field label={t("staffDocuments.remove.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
          <div className="sdoc-form__actions">
            <ActionButton busy={busy} doneLabel={false} type="submit" variant="danger">
              {t("staffDocuments.remove.confirm")}
            </ActionButton>
          </div>
        </form>
      ) : null}
      {mode === "views" ? (
        <div className="sdoc-views">
          {views === null ? (
            <p className="sdoc-muted">{t("staffDocuments.views.loading")}</p>
          ) : views.length === 0 ? (
            <p className="sdoc-muted">{t("staffDocuments.views.none")}</p>
          ) : (
            <ul>
              {views.map((v, i) => (
                <li key={`${v.at}-${i}`}>
                  {new Date(v.at).toLocaleString("en-IN", {
                    day: "2-digit",
                    month: "short",
                    hour: "2-digit",
                    minute: "2-digit",
                  })}
                  {" · "}
                  {v.by ?? t("staffDocuments.views.unknown")}
                </li>
              ))}
            </ul>
          )}
        </div>
      ) : null}
      <DocErrors errors={errors} />
    </li>
  );
}

/** A list of documents, most urgent first. */
export function DocumentList({
  docs,
  types,
  showStaff,
  isDesk,
  isOwner,
  actions,
  emptyKey,
}: {
  docs: StaffDocument[];
  types: DocumentType[];
  showStaff: boolean;
  isDesk: boolean;
  isOwner: boolean;
  actions: WithKey<StaffDocActions>;
  emptyKey: string;
}) {
  if (!docs.length) return <p className="sdoc-muted">{t(emptyKey)}</p>;
  return (
    <ul className="sdoc-list">
      {byUrgency(docs).map((d) => (
        <DocumentRow
          key={d.id}
          doc={d}
          types={types}
          showStaff={showStaff}
          isDesk={isDesk}
          isOwner={isOwner}
          actions={actions}
        />
      ))}
    </ul>
  );
}

/** Picks a staff member and goes to their documents. */
export function StaffPicker({
  staff,
  current,
}: {
  staff: { id: string; name: string }[];
  current?: string;
}) {
  const router = useRouter();
  return (
    <Field label={t("staffDocuments.overview.pickStaff")}>
      <Select
        value={current ?? ""}
        onChange={(e) =>
          router.push(
            e.target.value ? `/staff-documents?staff=${e.target.value}` : "/staff-documents",
          )
        }
        options={[
          { value: "", label: t("staffDocuments.overview.everyone") },
          ...staff.map((s) => ({ value: s.id, label: s.name })),
        ]}
      />
    </Field>
  );
}
