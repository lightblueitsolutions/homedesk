"use client";

import { useOnce } from "@/core/idempotency/use-once";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Button, Card, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  NOTE_REQUIRED,
  nextStatuses,
  type ComplaintDetail,
  type ComplaintErrorKey,
  type ComplaintPhotos,
  type ComplaintStatus,
  type ComplaintUpdateRow,
  type ComplaintsResult,
  type Option,
} from "../model";
import { EscalationBadge, PriorityBadge, StatusBadge } from "./ComplaintBadges";
import { ComplaintsErrors } from "./ComplaintsErrors";
import { ComplaintPhotosPanel, type PhotoActions } from "./ComplaintPhotosPanel";
import "./complaints.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface DetailActions {
  setStatus: (
    id: string,
    to: ComplaintStatus,
    note: string,
    key: string,
  ) => Promise<ComplaintsResult<{ id: string }>>;
  addNote: (id: string, note: string, key: string) => Promise<ComplaintsResult<{ id: string }>>;
  assign: (
    id: string,
    staffId: string,
    note: string,
    key: string,
  ) => Promise<ComplaintsResult<{ id: string }>>;
}

/** One line of the history in words. */
function updateText(u: ComplaintUpdateRow): string {
  if (u.kind === "status") {
    return u.from_status
      ? t("complaints.history.moved", {
          from: t(`complaints.status.${u.from_status}`),
          to: t(`complaints.status.${u.to_status ?? "open"}`),
        })
      : t("complaints.history.made");
  }
  if (u.kind === "assigned") return t("complaints.history.assigned");
  if (u.kind === "escalated") {
    return t(u.note === "to_owner" ? "complaints.history.toOwner" : "complaints.history.toManager");
  }
  return t("complaints.history.note");
}

/**
 * One complaint (Phase 3 section 10.1): who and what, its status with the next steps the rules allow,
 * a note box, giving it to someone else, and the whole history. Everything the database checks again.
 */
export function ComplaintDetailScreen({
  detail,
  staff,
  actions,
  photos,
  photoActions,
}: {
  detail: ComplaintDetail;
  staff: Option[];
  actions: DetailActions;
  photos?: ComplaintPhotos | null;
  photoActions?: PhotoActions;
}) {
  const router = useRouter();
  const formats = useFormats();
  const c = detail.complaint;
  // A note, a step and a hand-over are separate things: one that is saved says nothing of another.
  const once = useOnce();
  const onceNote = useOnce();
  const onceAssign = useOnce();
  const [move, setMove] = useState<ComplaintStatus | null>(null);
  const [moveNote, setMoveNote] = useState("");
  const [note, setNote] = useState("");
  const [assignTo, setAssignTo] = useState("");
  const [assignNote, setAssignNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<ComplaintErrorKey[]>([]);

  const run = async (
    what: object,
    go: (key: string) => Promise<ComplaintsResult<unknown>>,
    after: () => void,
    send = once,
  ) => {
    setBusy(true);
    setErrors([]);
    const r = await send((i) => go(i.requestKey), what);
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    after();
    router.refresh();
  };

  const closed = c.status === "closed";
  const people = staff.filter((s) => s.id !== c.assigned_staff_id);

  return (
    <div className="cmp">
      <PageHeader
        title={c.complaint_number}
        breadcrumbs={[t("complaints.list.title")]}
        meta={
          <>
            <StatusBadge status={c.status} />
            <PriorityBadge priority={c.priority} />
            <EscalationBadge complaint={c} />
          </>
        }
      />
      <Card>
        <dl className="cmp-facts">
          <div>
            <dt>{t("complaints.fields.customer")}</dt>
            <dd>
              <Link className="cmp-link" href={`/customers/${c.customer_id}`}>
                {c.customer_name ?? t("complaints.list.customerHidden")}
              </Link>
            </dd>
          </div>
          {c.job_id && c.job_number ? (
            <div>
              <dt>{t("complaints.fields.job")}</dt>
              <dd>
                <Link className="cmp-link" href={`/jobs/${c.job_id}`}>
                  {c.job_number}
                </Link>
              </dd>
            </div>
          ) : null}
          <div>
            <dt>{t("complaints.fields.category")}</dt>
            <dd>{c.category}</dd>
          </div>
          <div>
            <dt>{t("complaints.fields.assignedTo")}</dt>
            <dd>{c.assigned_name ?? t("complaints.list.someone")}</dd>
          </div>
          <div>
            <dt>{t("complaints.detail.madeOn")}</dt>
            <dd>
              {formats.dateTime(c.created_at)}
              {c.created_by_name ? ` · ${c.created_by_name}` : ""}
            </dd>
          </div>
          {c.escalated_to_bm_at ? (
            <div>
              <dt>{t("complaints.detail.escalated")}</dt>
              <dd>
                {t("complaints.detail.escalatedManager", {
                  time: formats.dateTime(c.escalated_to_bm_at),
                })}
                {c.escalated_to_ow_at
                  ? ` · ${t("complaints.detail.escalatedOwner", {
                      time: formats.dateTime(c.escalated_to_ow_at),
                    })}`
                  : ""}
              </dd>
            </div>
          ) : null}
        </dl>
        <h2 className="cmp-h2">{t("complaints.fields.description")}</h2>
        <p className="cmp-text">{c.description}</p>
        {c.resolution_note ? (
          <>
            <h2 className="cmp-h2">{t("complaints.fields.resolution")}</h2>
            <p className="cmp-text">{c.resolution_note}</p>
          </>
        ) : null}
      </Card>

      {photos && photoActions ? (
        <ComplaintPhotosPanel
          complaintId={c.id}
          data={photos}
          actions={photoActions}
          closed={closed}
        />
      ) : null}

      {detail.can_manage ? (
        <Card title={t("complaints.detail.actions")}>
          <div className="cmp-detail">
            <div className="cmp-moves">
              {nextStatuses(c.status).map((s) => (
                <ActionButton
                  key={s}
                  variant={move === s ? "primary" : "secondary"}
                  disabled={busy}
                  onAction={() => {
                    setErrors([]);
                    if (NOTE_REQUIRED.includes(s)) {
                      setMove(move === s ? null : s);
                      return;
                    }
                    void run(
                      { to: s },
                      (key) => actions.setStatus(c.id, s, "", key),
                      () => setMove(null),
                    );
                  }}
                  doneLabel={false}
                >
                  {t(`complaints.moveTo.${s}`)}
                </ActionButton>
              ))}
            </div>
            {move ? (
              <div className="cmp-detail">
                <Field
                  label={t(
                    move === "reopened"
                      ? "complaints.detail.reopenReason"
                      : "complaints.fields.resolution",
                  )}
                  required
                >
                  <textarea
                    className="cmp-textarea"
                    rows={3}
                    maxLength={4000}
                    value={moveNote}
                    onChange={(e) => setMoveNote(e.target.value)}
                  />
                </Field>
                <div className="cmp-actions cmp-actions--start">
                  <ActionButton
                    doneLabel={false}
                    variant="primary"
                    disabled={busy}
                    onAction={() =>
                      run(
                        { to: move, moveNote },
                        (key) => actions.setStatus(c.id, move, moveNote, key),
                        () => {
                          setMove(null);
                          setMoveNote("");
                        },
                      )
                    }
                  >
                    {t(`complaints.moveTo.${move}`)}
                  </ActionButton>
                  <Button variant="ghost" onClick={() => setMove(null)}>
                    {t("complaints.common.cancel")}
                  </Button>
                </div>
              </div>
            ) : null}

            <Field label={t("complaints.detail.addNote")}>
              <textarea
                className="cmp-textarea"
                rows={3}
                maxLength={4000}
                value={note}
                onChange={(e) => setNote(e.target.value)}
              />
            </Field>
            <div className="cmp-actions cmp-actions--start">
              <ActionButton
                doneLabel={false}
                variant="secondary"
                disabled={busy || !note.trim()}
                onAction={() =>
                  run(
                    { note },
                    (key) => actions.addNote(c.id, note, key),
                    () => setNote(""),
                    onceNote,
                  )
                }
              >
                {t("complaints.detail.saveNote")}
              </ActionButton>
            </div>

            {!closed && people.length ? (
              <div className="cmp-row">
                <Field label={t("complaints.detail.giveTo")}>
                  <Select
                    value={assignTo}
                    onChange={(e) => setAssignTo(e.target.value)}
                    options={[
                      { value: "", label: t("complaints.detail.choosePerson") },
                      ...people.map((p) => ({ value: p.id, label: p.name })),
                    ]}
                  />
                </Field>
                <Field label={t("complaints.detail.giveNote")}>
                  <textarea
                    className="cmp-textarea"
                    rows={2}
                    maxLength={4000}
                    value={assignNote}
                    onChange={(e) => setAssignNote(e.target.value)}
                  />
                </Field>
                <ActionButton
                  doneLabel={false}
                  variant="secondary"
                  disabled={busy || !assignTo}
                  onAction={() =>
                    run(
                      { assignTo, assignNote },
                      (key) => actions.assign(c.id, assignTo, assignNote, key),
                      () => {
                        setAssignTo("");
                        setAssignNote("");
                      },
                      onceAssign,
                    )
                  }
                >
                  {t("complaints.detail.give")}
                </ActionButton>
              </div>
            ) : null}
            <ComplaintsErrors errors={errors} />
          </div>
        </Card>
      ) : null}

      <Card title={t("complaints.detail.history")}>
        <ol className="cmp-timeline">
          {[...detail.updates].reverse().map((u) => (
            <li key={u.id} data-kind={u.kind}>
              <div className="cmp-timeline__head">
                <strong>{updateText(u)}</strong>
                <span>{formats.dateTime(u.created_at)}</span>
                {u.by_name ? <span>{u.by_name}</span> : null}
              </div>
              {u.note && u.kind !== "escalated" ? <p>{u.note}</p> : null}
            </li>
          ))}
        </ol>
      </Card>
    </div>
  );
}
