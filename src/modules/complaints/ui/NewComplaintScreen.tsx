"use client";
import { useOnce } from "@/core/idempotency/use-once";

import { readOrSay, sayNoConnection } from "@/core/ui/no-connection";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { ActionButton, Button, Card, Input, PageHeader, Select } from "@/core/ui";
import { useMakingPhoto } from "@/core/files/use-making-photo";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  PRIORITIES,
  type ComplaintErrorKey,
  type ComplaintOptions,
  type ComplaintsResult,
  type Option,
  type OrderPick,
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
  customerOrders,
  submit,
  photoActions,
}: {
  context: NewComplaintContext;
  branches: Option[];
  initialBranchId: string;
  initialOptions: ComplaintOptions | null;
  optionsFor: (branchId: string) => Promise<ComplaintOptions | null>;
  searchCustomers: (q: string) => Promise<CustomerPick[]>;
  customerOrders: (customerId: string) => Promise<OrderPick[]>;
  submit: (
    i: NewComplaintInput,
  ) => Promise<ComplaintsResult<{ id: string; complaint_number: string }>>;
  photoActions: Pick<PhotoActions, "prepare" | "abandon">;
}) {
  const router = useRouter();
  const formats = useFormats();
  const once = useOnce();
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
  const isMaking = useMakingPhoto();
  const [errors, setErrors] = useState<ComplaintErrorKey[]>([]);
  const [photos, setPhotos] = useState<WaitingPhoto[]>([]);
  // The complaint is saved, but some of its photos did not go through yet.
  const [saved, setSaved] = useState<{ id: string; number: string } | null>(null);
  const fromJob = Boolean(context.job);
  // The customer's orders, and the one the complaint is about when it is about one (P3-117).
  const [orders, setOrders] = useState<{ customerId: string; rows: OrderPick[] } | null>(null);
  const [jobId, setJobId] = useState("");
  const customerId = customer?.id ?? null;
  const orderPicks = orders && orders.customerId === customerId ? orders.rows : [];
  const order = orderPicks.find((o) => o.id === jobId) ?? null;
  // An order says where it happened.
  const where = order?.branch_id ?? branchId;

  useEffect(() => {
    if (fromJob || !customerId) return;
    let live = true;
    void readOrSay(customerOrders(customerId)).then((rows) => {
      if (live) setOrders({ customerId, rows: rows ?? [] });
    });
    return () => {
      live = false;
    };
  }, [fromJob, customerId, customerOrders]);

  // A different branch has its own people to give the complaint to.
  const loaded = useRef(initialOptions ? initialBranchId : "");
  const latest = useRef(0);
  const [asking, setAsking] = useState(false);
  const [askAgain, setAskAgain] = useState(0);
  useEffect(() => {
    if (fromJob || !where || where === loaded.current) return;
    loaded.current = where;
    const turn = ++latest.current;
    void (async () => {
      setAsking(true);
      const o = await readOrSay(optionsFor(where));
      // Only the latest question counts; it alone frees the button.
      if (turn !== latest.current) return;
      setAsking(false);
      setOptions(o);
      // Nothing came: the button below asks for this location's lists once more.
      if (!o) loaded.current = "";
      setStaffId(o?.default_staff_id ?? "");
      setCategoryId((c) =>
        o?.categories.some((x) => x.id === c) ? c : (o?.categories[0]?.id ?? ""),
      );
    })();
  }, [where, fromJob, optionsFor, askAgain]);

  // Search for the customer after a pause in typing.
  useEffect(() => {
    if (customer || query.trim().length < 3) return;
    let live = true;
    const id = setTimeout(() => {
      void searchCustomers(query).then((r) => {
        if (live) setPicks(r);
      }, sayNoConnection);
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
    const r = await once(submit, {
      customerId: customer.id,
      branchId: fromJob || order ? null : branchId,
      jobId: context.job?.id ?? order?.id ?? null,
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

  const canPickBranch = !fromJob && !order && branches.length > 1;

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
                    <Button
                      variant="ghost"
                      onClick={() => {
                        setCustomer(null);
                        setJobId("");
                      }}
                    >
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
          ) : orderPicks.length ? (
            <Field label={t("complaints.fields.job")} hint={t("complaints.new.jobHint")}>
              <Select
                value={jobId}
                onChange={(e) => setJobId(e.target.value)}
                options={[
                  { value: "", label: t("complaints.new.noJob") },
                  ...orderPicks.map((o) => ({
                    value: o.id,
                    label: [o.job_number, o.workspace_name, formats.date(o.created_at)]
                      .filter(Boolean)
                      .join(" · "),
                  })),
                ]}
              />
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
        {!options && !fromJob ? (
          <div className="cmp-row">
            <p className="cmp-notice">{t("complaints.new.listsMissing")}</p>
            <Button
              variant="secondary"
              disabled={asking || !where}
              onClick={() => setAskAgain((n) => n + 1)}
            >
              {t("complaints.new.listsAgain")}
            </Button>
          </div>
        ) : null}
        <div className="cmp-actions">
          <Button variant="ghost" onClick={() => router.back()}>
            {t("complaints.common.cancel")}
          </Button>
          <ActionButton
            doneLabel={false}
            variant="primary"
            disabled={busy || isMaking || !options}
            onAction={() => save()}
          >
            {busy ? t("complaints.common.saving") : t("complaints.new.save")}
          </ActionButton>
        </div>
      </Card>
    </div>
  );
}
