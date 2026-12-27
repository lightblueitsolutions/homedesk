"use client";

import Link from "next/link";
import { Phone } from "lucide-react";
import { useState, type ReactNode } from "react";
import { ActionButton, Badge, Button, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { displayPhone, isValidPhone } from "@/core/phone";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import { jobMapsUrl } from "@/modules/field/model";
import type { MissedKind } from "../entry-extras";
import { telHref } from "../dial";
import type { Sheet, SheetStage } from "../model";

export function stageState(
  s: SheetStage,
  current: SheetStage | null,
  completed: boolean,
  /** On an order on hold: the stage it was held at. The stages up to it are done, not those up to On hold. */
  held: SheetStage | null = null,
): "done" | "current" | "todo" {
  if (!current) return "todo";
  if (s.id === current.id) return completed ? "done" : "current";
  if (held) return s.tag !== "on_hold" && s.sort_order <= held.sort_order ? "done" : "todo";
  return s.sort_order < current.sort_order ? "done" : "todo";
}

export function Panel({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="jobs-panel">
      <h2 className="jobs-panel__title">{title}</h2>
      {children}
    </section>
  );
}

/** A picture that is there counts; one on its way is waited for; else one has to be added (DL-6217). */
export const photoState = <F,>(files: F[], isArriving: (file: F) => boolean) =>
  files.some((f) => !isArriving(f)) ? "there" : files.length ? "arriving" : "missing";

export function VerificationBox({
  sheet,
  photo,
  busy,
  onApprove,
  onReject,
}: {
  sheet: Sheet;
  photo: "there" | "arriving" | "missing";
  busy: boolean;
  onApprove: (note: string | null) => Promise<unknown> | void;
  onReject: () => void;
}) {
  const [note, setNote] = useState("");
  if (sheet.job.verification_decision === "approved") {
    return <p className="jobs-notice">{t("jobs.sheet.verificationApproved")}</p>;
  }
  return (
    <div className="jobs-verify">
      <p>
        {photo === "there"
          ? t("jobs.sheet.verifyHelp")
          : photo === "arriving"
            ? t("jobs.sheet.verifyArriving")
            : t("jobs.errors.photo_required")}
      </p>
      <Field label={t("jobs.sheet.note")}>
        <Input value={note} maxLength={300} onChange={(e) => setNote(e.target.value)} />
      </Field>
      <div className="jobs-actions">
        <ActionButton
          variant="primary"
          disabled={busy || photo !== "there"}
          onAction={() => onApprove(note.trim() || null)}
          doneLabel={false}
        >
          {t("jobs.sheet.approve")}
        </ActionButton>
        <Button variant="danger" disabled={busy} onClick={onReject}>
          {t("jobs.sheet.reject")}
        </Button>
      </div>
    </div>
  );
}

/** What the page says after a new entry, and which other order of the trip holds this one up. */
export function SheetNotices({
  created,
  missed,
  unlinked,
  heldUp,
}: {
  created: number;
  missed: MissedKind[];
  unlinked: string | null;
  heldUp: { id: string; number: string; why: string } | null;
}) {
  return (
    <>
      {created > 1 ? (
        <p className="jobs-notice" role="status">
          {t("jobs.sheet.createdTrip", { count: created })}
        </p>
      ) : created === 1 ? (
        <p className="jobs-notice" role="status">
          {t("jobs.sheet.created")}
        </p>
      ) : null}
      {missed.length ? (
        <p className="jobs-notice jobs-notice--warn" role="alert">
          {t("jobs.sheet.missed", {
            what: new Intl.ListFormat("en-GB", { type: "conjunction" }).format(
              missed.map((k) => t(`jobs.sheet.missedKind.${k}`)),
            ),
          })}{" "}
          {created > 1 ? t("jobs.sheet.missedTrip") : ""}
        </p>
      ) : null}
      {unlinked ? (
        <div className="jobs-notice jobs-notice--warn" role="alert">
          {t("jobs.sheet.unlinked")}{" "}
          <Link className="jobs-link-button jobs-link-button--quiet" href={unlinked}>
            {t("jobs.sheet.openUnlinked")}
          </Link>
        </div>
      ) : null}
      {heldUp ? (
        <div className="jobs-notice jobs-notice--warn" role="alert">
          {t("jobs.trip.heldUp", { number: heldUp.number, reason: heldUp.why })}{" "}
          <Link className="jobs-link-button jobs-link-button--quiet" href={`/jobs/${heldUp.id}`}>
            {t("jobs.trip.openOrder", { number: heldUp.number })}
          </Link>
        </div>
      ) : null}
    </>
  );
}

/** The customer: who it is for, the number to call, the address and the place given at first entry. */
export function CustomerPanel({
  sheet,
  countryCode,
  busy,
  onAddMobile,
}: {
  sheet: Sheet;
  countryCode: string;
  busy: boolean;
  onAddMobile: (mobile: string) => Promise<unknown> | void;
}) {
  const { job } = sheet;
  // One "Open map": the link given at first entry has its own place below (DL-321). Else the address
  // opens by its exact place, its link or its words; the middle of a PIN code area is no place (DL-5938).
  const isArea = sheet.address?.location_source === "pincode_centre";
  const mapHref =
    sheet.address && !job.location_link
      ? jobMapsUrl(
          isArea ? { ...sheet.address, latitude: null, longitude: null } : sheet.address,
          sheet.address.map_link,
        )
      : null;
  return (
    <Panel title={t("jobs.sheet.customerTitle")}>
      {sheet.customer ? (
        <>
          <Link href={`/customers/${sheet.customer.id}`} className="jobs-strong-link">
            {sheet.person?.name ?? sheet.customer.name}
          </Link>
          {sheet.person ? (
            <p className="jobs-muted">{t("jobs.card.forPerson", { name: sheet.customer.name })}</p>
          ) : null}
          {job.is_number_pending ? (
            <AddMobile busy={busy} countryCode={countryCode} onSave={onAddMobile} />
          ) : (
            <CallNumber
              name={sheet.person?.name ?? sheet.customer.name}
              mobile={sheet.customer.mobile}
              countryCode={countryCode}
            />
          )}
        </>
      ) : null}
      {sheet.address ? (
        <div className="jobs-address">
          <p>{sheet.address.address_text}</p>
          <p className="jobs-muted">
            {[sheet.address.landmark, sheet.address.pin_code].filter(Boolean).join(" · ")}
          </p>
          {mapHref ? (
            <p>
              <a href={mapHref} target="_blank" rel="noreferrer noopener">
                {t("jobs.sheet.openMap")}
              </a>
            </p>
          ) : null}
        </div>
      ) : (
        <p className="jobs-muted">{t("jobs.sheet.noAddress")}</p>
      )}
      {/* The location as given at first entry (DL-321): fixed, whatever the address says later. */}
      {job.location_kind !== "none" ? (
        <p>
          <Badge tone={job.location_kind === "map_link" ? "brand" : "neutral"} dot={false}>
            {t(`jobs.locationKind.${job.location_kind}`)}
          </Badge>{" "}
          {job.location_link ? (
            <a href={job.location_link} target="_blank" rel="noreferrer noopener">
              {t("jobs.sheet.openMap")}
            </a>
          ) : null}
        </p>
      ) : null}
    </Panel>
  );
}

/** What was asked for, when and how it came, who works on it and the other orders of its trip. */
export function RequestPanel({
  sheet,
  busy,
  onEdit,
}: {
  sheet: Sheet;
  busy: boolean;
  /** Given to who may change the request. */
  onEdit?: () => void;
}) {
  const formats = useFormats();
  const { job } = sheet;
  return (
    <Panel title={t("jobs.sheet.requestTitle")}>
      <p className="jobs-needs">{job.needs_text}</p>
      <dl className="jobs-dl">
        <dt>{t("jobs.entry.requestedOn")}</dt>
        <dd>
          {formats.day(job.requested_on)}
          {job.requested_window ? ` · ${job.requested_window}` : ""}
        </dd>
        <dt>{t("jobs.entry.source")}</dt>
        <dd>{t(`jobs.source.${job.order_source}`)}</dd>
        {job.is_deferred ? (
          <>
            <dt>{t("jobs.entry.callBackOn")}</dt>
            <dd>{formats.day(job.call_back_on)}</dd>
            <dt>{t("jobs.sheet.deferWhy")}</dt>
            <dd>
              {[
                job.defer_reason ? t(`jobs.defer.${job.defer_reason}`) : "",
                job.defer_reason_text ?? "",
              ]
                .filter(Boolean)
                .join(" · ")}
            </dd>
            {job.defer_offer ? (
              <>
                <dt>{t("jobs.sheet.deferOffer")}</dt>
                <dd>{job.defer_offer}</dd>
              </>
            ) : null}
          </>
        ) : null}
        <dt>{t("jobs.sheet.team")}</dt>
        <dd>
          {sheet.team.length ? sheet.team.map((m) => m.name).join(", ") : t("jobs.sheet.noTeam")}
        </dd>
      </dl>
      {onEdit ? (
        <div className="jobs-actions">
          <Button size="sm" variant="secondary" disabled={busy} onClick={onEdit}>
            {t("jobs.sheet.editRequest")}
          </Button>
        </div>
      ) : null}
      {sheet.trip_jobs.length ? (
        <p>
          {t("jobs.sheet.sameTrip")}{" "}
          {sheet.trip_jobs.map((tj, i) => (
            <span key={tj.id}>
              {i ? ", " : ""}
              <Link href={`/jobs/${tj.id}`} className="jobs-number">
                {tj.job_number}
              </Link>
            </span>
          ))}
        </p>
      ) : null}
      {job.trip_id ? (
        <div className="jobs-actions">
          <Link
            className="jobs-link-button jobs-link-button--quiet"
            href={`/jobs/trip/${job.trip_id}`}
          >
            {t("jobs.trip.open")}
          </Link>
        </div>
      ) : null}
    </Panel>
  );
}

/** The photos and files of the order. The form that adds one stands below the list. */
export function FilesPanel({
  files,
  busy,
  isBroken,
  isArriving,
  onOpen,
  mayRemove,
  onRemove,
  children,
}: {
  files: Sheet["files"];
  busy: boolean;
  isBroken: (file: { id: string }) => boolean;
  isArriving: (file: { id: string }) => boolean;
  onOpen: (path: string) => void;
  mayRemove: (file: { id: string }) => boolean;
  onRemove: (id: string) => void;
  children?: ReactNode;
}) {
  return (
    <Panel title={t("jobs.sheet.filesTitle")}>
      {files.length ? (
        <ul className="jobs-files">
          {files.map((f) => (
            <li key={f.id}>
              <span>{t(`jobs.purpose.${f.purpose}`)}</span>
              <span className="jobs-muted">
                {f.file_name ?? ""}
                {isBroken(f) ? ` · ${t("jobs.uploads.notFinished")}` : null}
                {isArriving(f) ? ` · ${t("jobs.uploads.arriving")}` : null}
              </span>
              <span className="order-uploads__buttons">
                {isBroken(f) || isArriving(f) ? null : (
                  <Button size="sm" variant="ghost" onClick={() => onOpen(f.storage_path)}>
                    {t("jobs.sheet.view")}
                  </Button>
                )}
                {mayRemove(f) ? (
                  <Button size="sm" variant="ghost" disabled={busy} onClick={() => onRemove(f.id)}>
                    {t("jobs.sheet.removeFile")}
                  </Button>
                ) : null}
              </span>
            </li>
          ))}
        </ul>
      ) : (
        <p className="jobs-muted">{t("jobs.sheet.noFiles")}</p>
      )}
      {children}
    </Panel>
  );
}

/**
 * The customer's number, and one press to call it. With numbers hidden on screen this link is how
 * the desk reaches the customer from the order (DL-5248).
 */
function CallNumber({
  name,
  mobile,
  countryCode,
}: {
  name: string;
  mobile: string | null;
  countryCode: string;
}) {
  if (!mobile) return null;
  const number = displayPhone(mobile);
  return (
    <a
      className="jobs-dial hd-focusable"
      href={telHref(mobile, countryCode)}
      aria-label={t("jobs.home.dial", { name, number })}
    >
      <Phone size={16} aria-hidden="true" />
      <span className="jobs-mono">{number}</span>
    </a>
  );
}

function AddMobile({
  busy,
  onSave,
  countryCode,
}: {
  busy: boolean;
  onSave: (mobile: string) => Promise<unknown> | void;
  countryCode: string;
}) {
  const [mobile, setMobile] = useState("");
  return (
    <div className="jobs-inline">
      <p className="jobs-muted">{t("jobs.card.numberPending")}</p>
      <Field label={t("jobs.entry.mobile")}>
        <PhoneInput value={mobile} defaultCode={countryCode} onChange={setMobile} />
      </Field>
      <ActionButton
        variant="secondary"
        disabled={busy || !isValidPhone(mobile)}
        onAction={() => onSave(mobile)}
      >
        {t("jobs.sheet.addMobile")}
      </ActionButton>
    </div>
  );
}

export function UploadForm({
  jobId,
  busy,
  onUpload,
}: {
  jobId: string;
  busy: boolean;
  onUpload: (fd: FormData) => Promise<unknown> | void;
}) {
  const [purpose, setPurpose] = useState("job_photo");
  const [file, setFile] = useState<File | null>(null);
  return (
    <div className="jobs-upload">
      <Field label={t("jobs.sheet.filePurpose")}>
        <Select
          value={purpose}
          onChange={(e) => setPurpose(e.target.value)}
          options={["job_photo", "verification_photo", "proof_of_delivery"].map((p) => ({
            value: p,
            label: t(`jobs.purpose.${p}`),
          }))}
        />
      </Field>
      <Field label={t("jobs.sheet.file")} hint={t("jobs.sheet.fileHint")}>
        <input
          type="file"
          accept="image/jpeg,image/png,image/webp,image/heic,image/heif"
          className="cust-file"
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
        />
      </Field>
      <ActionButton
        variant="secondary"
        disabled={busy || !file}
        busyLabel={t("core.feel.sending")}
        onAction={() => {
          if (!file) return;
          const fd = new FormData();
          fd.set("jobId", jobId);
          fd.set("purpose", purpose);
          fd.set("file", file);
          return onUpload(fd);
        }}
      >
        {t("jobs.sheet.upload")}
      </ActionButton>
    </div>
  );
}
