"use client";

import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { ActionButton, Button, Card, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  PRIORITIES,
  newKey,
  type ComplaintErrorKey,
  type ComplaintOptions,
  type ComplaintsResult,
  type Option,
  type Priority,
} from "../model";
import type { NewComplaintInput } from "../server/actions";
import { ComplaintsErrors } from "./ComplaintsErrors";
import "./complaints.css";
import { displayPhone } from "@/core/phone";
import { metaOf, uploadDirect } from "@/modules/jobs/direct-upload";
import type { PhotoActions } from "./ComplaintPhotosPanel";
import { NewComplaintPhotos, type WaitingPhoto } from "./NewComplaintPhotos";

export interface CustomerPick {
  id: string;
  name: string | null;
  mobile: string | null;
}

/** Where the form starts: a job, a customer, a low rating, or nothing (search for the customer). */
export interface NewComplaintContext {
  customer: CustomerPick | null;
  job: { id: string; job_number: string; branch_id: string } | null;
  ratingId: string | null;
}

/**
 * A new complaint (Phase 3 section 10.1): customer, job (when it comes from one), category,
 * priority, description, and who looks after it (the branch manager unless another is chosen).
 * A job, a customer page or a low rating opens it ready filled.
 */
export function NewComplaintScreen({
  context,
  branches,
  initialBranchId,
  initialOptions,
  optionsFor,
  searchCustomers,
  submit,
  photoActions,
}: {
  context: NewComplaintContext;
  branches: Option[];
  initialBranchId: string;
  initialOptions: ComplaintOptions | null;
  optionsFor: (branchId: string) => Promise<ComplaintOptions | null>;
  searchCustomers: (q: string) => Promise<CustomerPick[]>;
  submit: (
    i: NewComplaintInput,
  ) => Promise<ComplaintsResult<{ id: string; complaint_number: string }>>;
  photoActions: Pick<PhotoActions, "prepare" | "abandon">;
}) {
  const router = useRouter();
  const key = useRef(newKey());
  const [customer, setCustomer] = useState<CustomerPick | null>(context.customer);
  const [query, setQuery] = useState("");
  const [picks, setPicks] = useState<CustomerPick[]>([]);
  const [branchId, setBranchId] = useState(context.job?.branch_id ?? initialBranchId);
  const [options, setOptions] = useState(initialOptions);
  const [categoryId, setCategoryId] = useState(initialOptions?.categories[0]?.id ?? "");
  const [priority, setPriority] = useState<Priority>("normal");
  const [description, setDescription] = useState("");
  const [staffId, setStaffId] = useState(initialOptions?.default_staff_id ?? "");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<ComplaintErrorKey[]>([]);
  const [photos, setPhotos] = useState<WaitingPhoto[]>([]);
  // The complaint is saved, but some of its photos did not go through yet.
  const [saved, setSaved] = useState<{ id: string; number: string } | null>(null);
  const fromJob = Boolean(context.job);

  // A different branch has its own people to give the complaint to.
  const loaded = useRef(initialBranchId);
  useEffect(() => {
    if (fromJob || !branchId || branchId === loaded.current) return;
    loaded.current = branchId;
    let live = true;
    void optionsFor(branchId).then((o) => {
      if (!live) return;
      setOptions(o);
      setStaffId(o?.default_staff_id ?? "");
      setCategoryId((c) =>
        o?.categories.some((x) => x.id === c) ? c : (o?.categories[0]?.id ?? ""),
      );
    });
    return () => {
      live = false;
    };
  }, [branchId, fromJob, optionsFor]);

  // Search for the customer after a pause in typing.
  useEffect(() => {
    if (customer || query.trim().length < 3) return;
    let live = true;
    const id = setTimeout(() => {
      void searchCustomers(query).then((r) => {
        if (live) setPicks(r);
      });
    }, 250);
    return () => {
      live = false;
      clearTimeout(id);
    };
  }, [query, customer, searchCustomers]);

  const save = async () => {
    if (!customer) return setErrors(["customer_required"]);
    if (!categoryId) return setErrors(["category_invalid"]);
    if (!description.trim()) return setErrors(["description_required"]);
    setBusy(true);
    setErrors([]);
    const r = await submit({
      requestKey: key.current,
      customerId: customer.id,
      branchId: fromJob ? null : branchId,
      jobId: context.job?.id ?? null,
      ratingId: context.ratingId,
      categoryId,
      priority,
      description,
      assignedStaffId: staffId || null,
    });
    if (!r.ok) {
      setBusy(false);
      return setErrors(r.errors);
    }
    await sendPhotos(r.data.id, r.data.complaint_number);
  };

  /** The photos of a complaint that is saved, one after the other; then its page opens. */
  const sendPhotos = async (id: string, number: string) => {
    setBusy(true);
    const left: WaitingPhoto[] = [];
    for (const p of photos) {
      const sent = await uploadDirect<ComplaintErrorKey>(
        photoActions.prepare,
        photoActions.abandon,
        metaOf(id, p.file),
        p.file,
      ).catch(() => ({ ok: false as const }));
      if (!sent.ok) left.push(p);
    }
    setBusy(false);
    if (!left.length) return router.push(`/complaints/${id}`);
    setPhotos(left);
    setSaved({ id, number });
  };

  const canPickBranch = !fromJob && branches.length > 1;

  if (saved) {
    return (
      <div className="cmp">
        <PageHeader title={t("complaints.new.title")} breadcrumbs={[t("complaints.list.title")]} />
        <Card>
          <p role="status">
            {t("complaints.new.photosLeft", { number: saved.number, n: photos.length })}
          </p>
          <div className="cmp-actions">
            <Button variant="ghost" onClick={() => router.push(`/complaints/${saved.id}`)}>
              {t("complaints.new.open")}
            </Button>
            <ActionButton
              doneLabel={false}
              variant="primary"
              disabled={busy}
              onAction={() => sendPhotos(saved.id, saved.number)}
            >
              {busy
                ? t("complaints.photos.uploading")
                : t("complaints.new.photosAgain", { n: photos.length })}
            </ActionButton>
          </div>
        </Card>
      </div>
    );
  }

  return (
    <div className="cmp">
      <PageHeader title={t("complaints.new.title")} breadcrumbs={[t("complaints.list.title")]} />
      {context.ratingId ? <p className="cmp-notice">{t("complaints.new.fromRating")}</p> : null}
      <Card>
        <div className="cmp-form">
          <div className="cmp-form__wide">
            {customer ? (
              <Field label={t("complaints.fields.customer")}>
                <div className="cmp-row">
                  <span>
                    {customer.name ?? t("complaints.list.customerHidden")}
                    {customer.mobile ? ` · ${displayPhone(customer.mobile)}` : ""}
                  </span>
                  {context.customer || fromJob ? null : (
                    <Button variant="ghost" onClick={() => setCustomer(null)}>
                      {t("complaints.new.changeCustomer")}
                    </Button>
                  )}
                </div>
              </Field>
            ) : (
              <Field
                label={t("complaints.fields.customer")}
                hint={t("complaints.new.customerHint")}
                required
              >
                <Input
                  type="search"
                  autoFocus
                  value={query}
                  maxLength={40}
                  onChange={(e) => setQuery(e.target.value)}
                />
              </Field>
            )}
            {!customer && query.trim().length >= 3 && picks.length ? (
              <ul className="cmp-picks">
                {picks.map((p) => (
                  <li key={p.id}>
                    <button
                      type="button"
                      onClick={() => {
                        setCustomer(p);
                        setPicks([]);
                      }}
                    >
                      {p.name ?? t("complaints.list.customerHidden")}
                      {p.mobile ? ` · ${displayPhone(p.mobile)}` : ""}
                    </button>
                  </li>
                ))}
              </ul>
            ) : null}
          </div>
          {context.job ? (
            <Field label={t("complaints.fields.job")}>
              <span>{context.job.job_number}</span>
            </Field>
          ) : null}
          {canPickBranch ? (
            <Field label={t("complaints.fields.branch")} required>
              <Select
                value={branchId}
                onChange={(e) => setBranchId(e.target.value)}
                options={branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          ) : null}
          <Field label={t("complaints.fields.category")} required>
            <Select
              value={categoryId}
              onChange={(e) => setCategoryId(e.target.value)}
              options={(options?.categories ?? []).map((c) => ({ value: c.id, label: c.label }))}
            />
          </Field>
          <fieldset className="cmp-segment">
            <legend>{t("complaints.fields.priority")}</legend>
            {PRIORITIES.map((p) => (
              <button
                key={p}
                type="button"
                aria-pressed={priority === p}
                onClick={() => setPriority(p)}
              >
                {t(`complaints.priority.${p}Choice`)}
              </button>
            ))}
          </fieldset>
          <Field label={t("complaints.fields.assignedTo")} required>
            <Select
              value={staffId}
              onChange={(e) => setStaffId(e.target.value)}
              options={(options?.staff ?? []).map((s) => ({ value: s.id, label: s.name }))}
            />
          </Field>
          <div className="cmp-form__wide">
            <Field label={t("complaints.fields.description")} required>
              <textarea
                className="cmp-textarea"
                rows={5}
                maxLength={4000}
                value={description}
                onChange={(e) => setDescription(e.target.value)}
              />
            </Field>
          </div>
          <div className="cmp-form__wide">
            <NewComplaintPhotos photos={photos} setPhotos={setPhotos} disabled={busy} />
          </div>
        </div>
        <ComplaintsErrors errors={errors} />
        <div className="cmp-actions">
          <Button variant="ghost" onClick={() => router.back()}>
            {t("complaints.common.cancel")}
          </Button>
          <ActionButton
            doneLabel={false}
            variant="primary"
            disabled={busy || !options}
            onAction={() => save()}
          >
            {busy ? t("complaints.common.saving") : t("complaints.new.save")}
          </ActionButton>
        </div>
      </Card>
    </div>
  );
}
