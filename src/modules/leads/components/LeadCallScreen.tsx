"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Button, Card, Input, PageHeader, Select, toast } from "@/core/ui";
import { t } from "@/core/i18n";
import { isoToZoned, zonedToIso } from "@/core/regional/days";
import { useFormats } from "@/core/regional/RegionalProvider";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { Field } from "@/modules/customers/components/Field";
import {
  LEAD_SOURCES,
  MAX_UNANSWERED,
  isOpen,
  type CallOutcome,
  type LeadCall,
  type LeadDetail,
  type LeadsErrorKey,
  type LeadsResult,
  type LeadSource,
  type Option,
} from "../model";
import { DialNumber } from "./DialNumber";
import { CustomerNote, StatusBadge } from "./LeadsListScreen";
import { LeadsErrors } from "./LeadsErrors";
import { OutcomePanel, type OutcomeInput } from "./OutcomePanel";

export interface LeadEdit {
  leadId: string;
  mobile?: string;
  name?: string | null;
  areaText?: string | null;
  pinCode?: string | null;
  workspaceId?: string | null;
  source?: LeadSource;
  campaignName?: string | null;
  notes?: string | null;
  nextCallAt?: string | null;
  ownerId?: string;
  branchId?: string;
}

/** Earlier calls, newest first: outcome, when, who, and what was said. */
export function CallHistory({ calls }: { calls: LeadCall[] }) {
  const formats = useFormats();
  return (
    <Card title={t("leads.call.history")}>
      {calls.length === 0 ? (
        <p className="leads-muted">{t("leads.call.noCalls")}</p>
      ) : (
        <ol className="leads-history">
          {calls.map((c) => (
            <li key={c.id} className="leads-history__item">
              <span className="leads-history__outcome">{t(`leads.outcomes.${c.outcome}`)}</span>
              <span className="leads-muted">
                {t("leads.call.by", {
                  when: formats.dateTime(c.created_at),
                  name: c.by_name ?? "",
                })}
              </span>
              {c.next_call_at ? (
                <span className="leads-muted">
                  {t("leads.call.nextOn", { when: formats.dateTime(c.next_call_at) })}
                </span>
              ) : null}
              {c.reason ? <span>{c.reason}</span> : null}
              {c.note ? <span>{c.note}</span> : null}
              {c.converted_job_id ? (
                <Link className="leads-link" href={`/jobs/${c.converted_job_id}`}>
                  {t("leads.call.openJob")}
                </Link>
              ) : null}
            </li>
          ))}
        </ol>
      )}
    </Card>
  );
}

/**
 * The lead call screen (section 4.1, the lead owner; BM and OW of the branch too): the number in
 * large print to tap and dial, the "Already a customer" note, what happened on the call, the
 * lead's details and every earlier call. Phone first: one column, one main action.
 */
export function LeadCallScreen({
  lead,
  timeZone,
  countryCode,
  workspaces,
  branches,
  owners,
  saveCall,
  saveLead,
}: {
  lead: LeadDetail;
  timeZone: string;
  countryCode: string;
  workspaces: Option[];
  branches: Option[];
  owners: Option[];
  saveCall: WithKey<(input: OutcomeInput & { leadId: string }) => Promise<LeadsResult<unknown>>>;
  saveLead: WithKey<(input: LeadEdit) => Promise<LeadsResult<unknown>>>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const open = isOpen(lead.status);
  const [editing, setEditing] = useState(false);

  const saved = (o: CallOutcome) => {
    // The result floats over the page and never pushes it down (standard 8.1 section 25.2).
    toast.success(t("leads.call.saved", { outcome: t(`leads.outcomes.${o}`) }));
    router.refresh();
  };

  return (
    <div className="leads leads--call">
      <PageHeader
        title={lead.name ?? t("leads.list.noName")}
        breadcrumbs={[t("leads.mine.title")]}
        meta={<StatusBadge lead={lead} />}
      />
      <section className="leads-callhead" aria-label={t("leads.call.contact")}>
        {lead.mobile ? (
          <DialNumber mobile={lead.mobile} countryCode={countryCode} />
        ) : (
          <p className="leads-notice">{t("leads.list.numberRemoved")}</p>
        )}
        <CustomerNote lead={lead} />
        <dl className="leads-facts">
          {open ? (
            <>
              <dt>{t("leads.fields.nextCall")}</dt>
              <dd>{formats.dateTime(lead.next_call_at ?? lead.created_at)}</dd>
              <dt>{t("leads.fields.attempts")}</dt>
              <dd>
                {t("leads.list.attempts", { n: lead.unanswered_attempts, max: MAX_UNANSWERED })}
              </dd>
            </>
          ) : null}
          {lead.workspace_name ? (
            <>
              <dt>{t("leads.fields.workspace")}</dt>
              <dd>{lead.workspace_name}</dd>
            </>
          ) : null}
          {lead.area_text || lead.pin_code ? (
            <>
              <dt>{t("leads.fields.area")}</dt>
              <dd>{[lead.area_text, lead.pin_code].filter(Boolean).join(", ")}</dd>
            </>
          ) : null}
          <dt>{t("leads.fields.source")}</dt>
          <dd>
            {t(`leads.sources.${lead.source}`)}
            {lead.campaign_name ? ` · ${lead.campaign_name}` : ""}
          </dd>
          <dt>{t("leads.fields.owner")}</dt>
          <dd>{lead.owner_name ?? ""}</dd>
          {lead.notes ? (
            <>
              <dt>{t("leads.fields.notes")}</dt>
              <dd>{lead.notes}</dd>
            </>
          ) : null}
          {lead.closed_reason ? (
            <>
              <dt>{t("leads.fields.closedReason")}</dt>
              <dd>{lead.closed_reason}</dd>
            </>
          ) : null}
        </dl>
        {lead.converted_job_id ? (
          <Link className="leads-link" href={`/jobs/${lead.converted_job_id}`}>
            {t("leads.call.convertedTo", { number: lead.converted_job_number ?? "" })}
          </Link>
        ) : null}
      </section>

      {open && lead.can_work ? (
        <OutcomePanel
          convertHref={`/leads/${lead.id}/convert`}
          timeZone={timeZone}
          save={(input) =>
            keyedAnswer(saveCall, "LeadCallScreen.saveCall")({ ...input, leadId: lead.id })
          }
          onSaved={saved}
        />
      ) : null}

      {open && lead.can_work ? (
        editing ? (
          <EditLead
            lead={lead}
            countryCode={countryCode}
            timeZone={timeZone}
            workspaces={workspaces}
            branches={branches}
            owners={owners}
            save={saveLead}
            onDone={(changed) => {
              setEditing(false);
              if (changed) {
                toast.success(t("leads.edit.saved"));
                router.refresh();
              }
            }}
          />
        ) : (
          <div className="leads-actions leads-actions--start">
            <Button variant="secondary" onClick={() => setEditing(true)}>
              {t("leads.edit.open")}
            </Button>
          </div>
        )
      ) : null}

      <CallHistory calls={lead.calls} />
    </div>
  );
}

function EditLead({
  lead,
  countryCode,
  timeZone,
  workspaces,
  branches,
  owners,
  save,
  onDone,
}: {
  countryCode: string;
  lead: LeadDetail;
  timeZone: string;
  workspaces: Option[];
  branches: Option[];
  owners: Option[];
  save: WithKey<(input: LeadEdit) => Promise<LeadsResult<unknown>>>;
  onDone: (changed: boolean) => void;
}) {
  const [f, setF] = useState({
    mobile: lead.mobile ?? "",
    name: lead.name ?? "",
    areaText: lead.area_text ?? "",
    pinCode: lead.pin_code ?? "",
    workspaceId: lead.workspace_id ?? "",
    source: lead.source,
    campaignName: lead.campaign_name ?? "",
    notes: lead.notes ?? "",
    nextCall: lead.next_call_at ? isoToZoned(lead.next_call_at, timeZone) : "",
    ownerId: lead.owner_staff_id,
    branchId: lead.branch_id,
  });
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<LeadsErrorKey[]>([]);
  const set = (patch: Partial<typeof f>) => setF((x) => ({ ...x, ...patch }));

  const submit = async () => {
    const next = f.nextCall ? zonedToIso(f.nextCall, timeZone) : null;
    if (f.nextCall && !next) return setErrors(["next_call_invalid"]);
    setBusy(true);
    setErrors([]);
    const input: LeadEdit = {
      leadId: lead.id,
      mobile: f.mobile,
      name: f.name.trim() || null,
      areaText: f.areaText.trim() || null,
      pinCode: f.pinCode.trim() || null,
      workspaceId: f.workspaceId || null,
      source: f.source,
      campaignName: f.campaignName.trim() || null,
      notes: f.notes.trim() || null,
      nextCallAt: next,
    };
    if (lead.can_manage) {
      input.ownerId = f.ownerId;
      input.branchId = f.branchId;
    }
    const r = await keyedAnswer(save, "EditLead.save")(input);
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    onDone(true);
  };

  return (
    <Card title={t("leads.edit.title")}>
      <div className="leads-form">
        <Field label={t("leads.fields.mobile")} required>
          <PhoneInput
            value={f.mobile}
            defaultCode={countryCode}
            onChange={(mobile) => set({ mobile })}
          />
        </Field>
        <Field label={t("leads.fields.name")}>
          <Input value={f.name} maxLength={120} onChange={(e) => set({ name: e.target.value })} />
        </Field>
        <Field label={t("leads.fields.areaText")}>
          <Input
            value={f.areaText}
            maxLength={120}
            onChange={(e) => set({ areaText: e.target.value })}
          />
        </Field>
        <Field label={t("leads.fields.pinCode")}>
          <Input
            value={f.pinCode}
            maxLength={10}
            onChange={(e) => set({ pinCode: e.target.value })}
          />
        </Field>
        <Field label={t("leads.fields.workspace")}>
          <Select
            value={f.workspaceId}
            onChange={(e) => set({ workspaceId: e.target.value })}
            options={[
              { value: "", label: t("leads.fields.noWorkspace") },
              ...workspaces.map((w) => ({ value: w.id, label: w.name })),
            ]}
          />
        </Field>
        <Field label={t("leads.fields.source")} required>
          <Select
            value={f.source}
            onChange={(e) => set({ source: e.target.value as LeadSource })}
            options={LEAD_SOURCES.map((s) => ({ value: s, label: t(`leads.sources.${s}`) }))}
          />
        </Field>
        <Field label={t("leads.fields.campaign")}>
          <Input
            value={f.campaignName}
            maxLength={120}
            onChange={(e) => set({ campaignName: e.target.value })}
          />
        </Field>
        <Field label={t("leads.fields.nextCall")}>
          <Input
            type="datetime-local"
            value={f.nextCall}
            onChange={(e) => set({ nextCall: e.target.value })}
          />
        </Field>
        {lead.can_manage ? (
          <>
            {branches.length > 1 ? (
              <Field label={t("leads.fields.branch")} required>
                <Select
                  value={f.branchId}
                  onChange={(e) => set({ branchId: e.target.value })}
                  options={branches.map((b) => ({ value: b.id, label: b.name }))}
                />
              </Field>
            ) : null}
            <Field label={t("leads.fields.owner")} required>
              <Select
                value={f.ownerId}
                onChange={(e) => set({ ownerId: e.target.value })}
                options={(owners.some((o) => o.id === f.ownerId)
                  ? owners
                  : [{ id: f.ownerId, name: lead.owner_name ?? "" }, ...owners]
                ).map((o) => ({ value: o.id, label: o.name }))}
              />
            </Field>
          </>
        ) : null}
        <Field label={t("leads.fields.notes")}>
          <Input
            value={f.notes}
            maxLength={2000}
            onChange={(e) => set({ notes: e.target.value })}
          />
        </Field>
      </div>
      <LeadsErrors errors={errors} />
      <div className="leads-actions">
        <Button variant="ghost" onClick={() => onDone(false)}>
          {t("leads.common.cancel")}
        </Button>
        <ActionButton variant="primary" busy={busy} onAction={submit} doneLabel={false}>
          {t("leads.edit.save")}
        </ActionButton>
      </div>
    </Card>
  );
}
