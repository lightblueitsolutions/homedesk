"use client";
import { readOrSay } from "@/core/ui/no-connection";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import { ActionButton, Button, Card, Input, PageHeader, Select, toast } from "@/core/ui";
import { t } from "@/core/i18n";
import { displayPhone } from "@/core/phone";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  REPEAT_UNITS,
  addMonths,
  dayOfMonth,
  inputProblems,
  isDay,
  previewDates,
  startInput,
  type FormData,
  type PlanInput,
  type RecurringErrorKey,
  type RecurringResult,
  type RepeatUnit,
} from "../model";
import { RecurringErrors } from "./parts";

export interface CustomerPick {
  id: string;
  name: string | null;
  mobile: string | null;
}

/** First step of a new recurring order that does not start from a customer: who is it for? */
export function ChooseCustomerScreen({
  search,
}: {
  search: (q: string) => Promise<CustomerPick[]>;
}) {
  const router = useRouter();
  const [query, setQuery] = useState("");
  const [picks, setPicks] = useState<CustomerPick[]>([]);
  const long = query.trim().length >= 3;
  useEffect(() => {
    if (!long) return;
    let live = true;
    const id = setTimeout(() => {
      void readOrSay(search(query)).then((r) => {
        if (live && r) setPicks(r);
      });
    }, 250);
    return () => {
      live = false;
      clearTimeout(id);
    };
  }, [query, long, search]);
  return (
    <div className="cmp">
      <PageHeader title={t("recurring.form.newTitle")} breadcrumbs={[t("recurring.list.title")]} />
      <Card>
        <Field
          label={t("recurring.fields.customer")}
          hint={t("recurring.form.chooseCustomer")}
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
        {long && picks.length ? (
          <ul className="cmp-picks">
            {picks.map((p) => (
              <li key={p.id}>
                <button
                  type="button"
                  onClick={() => router.push(`/recurring/new?customer=${p.id}`)}
                >
                  {p.name ?? t("recurring.common.noName")}
                  {p.mobile ? ` · ${displayPhone(p.mobile)}` : ""}
                </button>
              </li>
            ))}
          </ul>
        ) : null}
      </Card>
    </div>
  );
}

/**
 * A new recurring order, or a change to one (Phase 2 section 5.3). It opens ready filled: every
 * month, from today or from the copied order, for as long as the company allows, 2 days ahead,
 * offered by the person who is signed in. The first dates show at once under the form.
 */
export function PlanForm({
  form,
  signerName,
  create,
  edit,
}: {
  form: FormData;
  /** Who offered it, also when they no longer work here. */
  signerName?: string | null;
  create: WithKey<
    (customerId: string, i: PlanInput) => Promise<RecurringResult<{ plan_id: string }>>
  >;
  edit: WithKey<
    (
      planId: string,
      edits: number,
      reason: string,
      i: PlanInput,
    ) => Promise<RecurringResult<{ plan_id: string }>>
  >;
}) {
  const router = useRouter();
  const formats = useFormats();
  const plan = form.plan;
  const customer = form.customer;
  const [input, setInput] = useState(() => startInput(form));
  const [endTouched, setEndTouched] = useState(Boolean(plan));
  const [domTouched, setDomTouched] = useState(Boolean(plan));
  const [reason, setReason] = useState("");
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);
  const set = (patch: Partial<PlanInput>) => setInput((i) => ({ ...i, ...patch }));

  const branch = form.branches.find((b) => b.id === input.branch_id);
  const dates = useMemo(() => previewDates(input, 6), [input]);

  // The last day and the day of the month follow the first day until the person sets them.
  const setFirst = (first_on: string) =>
    set({
      first_on,
      ...(isDay(first_on) && !endTouched ? { ends_on: addMonths(first_on, form.max_months) } : {}),
      ...(isDay(first_on) && !domTouched ? { day_of_month: String(dayOfMonth(first_on)) } : {}),
    });
  const setBranch = (id: string) => {
    const next = form.branches.find((b) => b.id === id);
    const keep = plan || next?.workspaces.some((w) => w.id === input.workspace_id);
    set({ branch_id: id, ...(keep ? {} : { workspace_id: next?.workspaces[0]?.id ?? "" }) });
  };

  const save = async () => {
    const problems = inputProblems(input, form);
    if (plan && reason.trim().length < 3) problems.push("reason_required");
    setErrors(problems);
    if (problems.length || !customer) return;
    const r = plan
      ? await keyedAnswer(edit, "PlanForm.edit")(plan.id, plan.edits, reason.trim(), input)
      : await keyedAnswer(create, "PlanForm.create")(customer.id, input);
    if (!r.ok) return setErrors(r.errors);
    toast.success(t(plan ? "recurring.form.changed" : "recurring.form.made"));
    router.push(`/recurring/${r.data.plan_id}`);
    router.refresh();
  };

  if (!customer) return null;
  if (!form.branches.length) return <p className="cmp-empty">{t("recurring.form.noBranches")}</p>;
  const standing = input.plan_type === "standing_order";
  const signerFixed = Boolean(plan?.confirmed_at);
  // Someone who left is still named; the list holds only who works here now.
  const signers =
    plan && !form.staff.some((s) => s.id === plan.signed_by_staff_id)
      ? [
          { id: plan.signed_by_staff_id, name: signerName ?? t("recurring.common.noName") },
          ...form.staff,
        ]
      : form.staff;

  return (
    <div className="cmp">
      <PageHeader
        title={t(plan ? "recurring.form.editTitle" : "recurring.form.newTitle")}
        breadcrumbs={[t("recurring.list.title")]}
      />
      {customer.stops_contact ? (
        <p className="cmp-error" role="alert">
          {t("recurring.form.stopsContact")}
        </p>
      ) : null}
      {form.start.from_job ? (
        <p className="cmp-notice">{t("recurring.form.fromJob", { number: form.start.from_job })}</p>
      ) : null}
      {plan ? <p className="cmp-notice">{t("recurring.form.fixedNote")}</p> : null}
      <Card>
        <div className="cmp-form">
          <div className="cmp-form__wide">
            <Field label={t("recurring.fields.customer")}>
              <span className="cmp-row">
                <span>
                  {customer.name ?? t("recurring.common.noName")}
                  {customer.mobile ? ` · ${displayPhone(customer.mobile)}` : ""}
                </span>
                {plan ? null : (
                  <Link className="cmp-link" href="/recurring/new">
                    {t("recurring.form.changeCustomer")}
                  </Link>
                )}
              </span>
            </Field>
          </div>
          {plan ? null : (
            <div className="cmp-form__wide rec-stack">
              <fieldset className="cmp-segment">
                <legend>{t("recurring.fields.kind")}</legend>
                {(["standing_order", "reminder"] as const).map((k) => (
                  <button
                    key={k}
                    type="button"
                    aria-pressed={input.plan_type === k}
                    onClick={() => set({ plan_type: k })}
                  >
                    {t(`recurring.type.${k}`)}
                  </button>
                ))}
              </fieldset>
              <p className="cmp-muted">{t(`recurring.typeHint.${input.plan_type}`)}</p>
            </div>
          )}
          {form.branches.length > 1 || !branch ? (
            <Field label={t("recurring.fields.branch")} required>
              <Select
                value={input.branch_id}
                onChange={(e) => setBranch(e.target.value)}
                options={[
                  ...(branch ? [] : [{ value: "", label: t("recurring.form.choose") }]),
                  ...form.branches.map((b) => ({ value: b.id, label: b.name })),
                ]}
              />
            </Field>
          ) : null}
          {plan ? null : (
            <Field label={t("recurring.fields.workspace")} required>
              <Select
                value={input.workspace_id}
                onChange={(e) => set({ workspace_id: e.target.value })}
                options={(branch?.workspaces ?? []).map((w) => ({ value: w.id, label: w.name }))}
              />
            </Field>
          )}
          {form.people.length ? (
            <Field label={t("recurring.fields.person")}>
              <Select
                value={input.person_id}
                onChange={(e) => set({ person_id: e.target.value })}
                options={[
                  { value: "", label: customer.name ?? t("recurring.form.anyPerson") },
                  ...form.people.map((p) => ({
                    value: p.id,
                    label: p.relation ? `${p.name} (${p.relation})` : p.name,
                  })),
                ]}
              />
            </Field>
          ) : null}
          {form.addresses.length ? (
            <Field label={t("recurring.fields.address")} required={standing}>
              <Select
                value={input.address_id}
                onChange={(e) => set({ address_id: e.target.value })}
                options={[
                  ...(standing && input.address_id
                    ? []
                    : [
                        {
                          value: "",
                          label: t(
                            standing ? "recurring.form.choose" : "recurring.form.noAddressChoice",
                          ),
                        },
                      ]),
                  ...form.addresses.map((a) => ({
                    value: a.id,
                    label: [a.label, a.address_text].filter(Boolean).join(": "),
                  })),
                ]}
              />
            </Field>
          ) : standing ? (
            <p className="cmp-notice">
              {t("recurring.form.noAddress")}{" "}
              <Link className="cmp-link" href={`/customers/${customer.id}`}>
                {t("recurring.form.openCustomer")}
              </Link>
            </p>
          ) : null}
          <div className="cmp-form__wide">
            <Field label={t("recurring.fields.needs")} required>
              <textarea
                className="cmp-textarea"
                rows={3}
                maxLength={2000}
                value={input.needs_text}
                onChange={(e) => set({ needs_text: e.target.value })}
              />
            </Field>
          </div>
          <Field label={t("recurring.fields.every")} required>
            <Input
              type="number"
              inputMode="numeric"
              min={1}
              max={366}
              value={input.repeat_every}
              onChange={(e) => set({ repeat_every: e.target.value })}
            />
          </Field>
          <Field label={t("recurring.fields.unit")} required>
            <Select
              value={input.repeat_unit}
              onChange={(e) => set({ repeat_unit: e.target.value as RepeatUnit })}
              options={REPEAT_UNITS.map((u) => ({ value: u, label: t(`recurring.unit.${u}`) }))}
            />
          </Field>
          {input.repeat_unit === "month" ? (
            <Field label={t("recurring.fields.dayOfMonth")} required>
              <Select
                value={input.day_of_month}
                onChange={(e) => {
                  setDomTouched(true);
                  set({ day_of_month: e.target.value });
                }}
                options={Array.from({ length: 28 }, (_, i) => ({
                  value: String(i + 1),
                  label: String(i + 1),
                }))}
              />
            </Field>
          ) : null}
          <Field label={t("recurring.fields.firstOn")} required>
            <Input
              type="date"
              value={input.first_on}
              min={plan ? undefined : form.today}
              onChange={(e) => setFirst(e.target.value)}
            />
          </Field>
          <Field
            label={t("recurring.fields.endsOn")}
            hint={t("recurring.form.endHint", { months: form.max_months })}
            required
          >
            <Input
              type="date"
              value={input.ends_on}
              min={input.first_on || undefined}
              onChange={(e) => {
                setEndTouched(true);
                set({ ends_on: e.target.value });
              }}
            />
          </Field>
          <Field
            label={t("recurring.fields.daysAhead")}
            hint={t("recurring.form.daysAheadHint")}
            required
          >
            <Input
              type="number"
              inputMode="numeric"
              min={0}
              max={30}
              value={input.days_ahead}
              onChange={(e) => set({ days_ahead: e.target.value })}
            />
          </Field>
          <Field label={t("recurring.fields.amount")} hint={t("recurring.form.amountHint")}>
            <Input
              inputMode="decimal"
              maxLength={14}
              value={input.expected_amount}
              onChange={(e) => set({ expected_amount: e.target.value })}
            />
          </Field>
          <Field
            label={t("recurring.fields.signedBy")}
            hint={t(signerFixed ? "recurring.form.signedByFixed" : "recurring.form.signedByHint")}
            required
          >
            <Select
              value={input.signed_by_staff_id}
              disabled={signerFixed}
              onChange={(e) => set({ signed_by_staff_id: e.target.value })}
              options={[
                ...(input.signed_by_staff_id
                  ? []
                  : [{ value: "", label: t("recurring.form.choose") }]),
                ...signers.map((s) => ({ value: s.id, label: s.name })),
              ]}
            />
          </Field>
          <div className="cmp-form__wide">
            <Field
              label={t("recurring.fields.approvalNote")}
              hint={t("recurring.form.approvalHint")}
            >
              <Input
                value={input.approval_note}
                maxLength={300}
                onChange={(e) => set({ approval_note: e.target.value })}
              />
            </Field>
          </div>
          {plan ? (
            <div className="cmp-form__wide">
              <Field label={t("recurring.form.editReason")} required>
                <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
              </Field>
            </div>
          ) : null}
        </div>
        {dates.length ? (
          <section className="rec-stack rec-preview" aria-label={t("recurring.form.preview")}>
            <h2 className="cmp-h2">{t("recurring.form.preview")}</h2>
            <ul className="rec-days">
              {dates.map((d) => (
                <li key={d}>{formats.weekday(d)}</li>
              ))}
            </ul>
            <p className="cmp-muted">
              {t("recurring.form.previewNote")}
              {plan ? null : ` ${t("recurring.form.next")}`}
            </p>
          </section>
        ) : null}
        <RecurringErrors errors={errors} />
        <div className="cmp-actions">
          <Button variant="ghost" onClick={() => router.back()}>
            {t("recurring.common.cancel")}
          </Button>
          <ActionButton
            variant="primary"
            doneLabel={false}
            disabled={customer.stops_contact}
            onAction={save}
          >
            {t(plan ? "recurring.form.saveEdit" : "recurring.form.save")}
          </ActionButton>
        </div>
      </Card>
    </div>
  );
}
