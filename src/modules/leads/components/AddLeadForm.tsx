"use client";
import { readOrSay } from "@/core/ui/no-connection";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { ActionButton, Button, Card, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { zonedToIso } from "@/core/regional/days";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { Field } from "@/modules/customers/components/Field";
import { isCompleteMobile, normalisePhone } from "@/modules/customers/lib/phone";
import {
  LEAD_SOURCES,
  type LeadsErrorKey,
  type LeadsResult,
  type LeadSource,
  type Option,
} from "../model";
import { LeadsErrors } from "./LeadsErrors";

export interface AddLeadInput {
  branchId: string;
  ownerId: string | null;
  mobile: string;
  name: string | null;
  areaText: string | null;
  pinCode: string | null;
  workspaceId: string | null;
  source: LeadSource;
  campaignName: string | null;
  notes: string | null;
  nextCallAt: string | null;
}

/**
 * Add one lead (a walk-in enquiry, a referral, a campaign reply). Staff with "Work leads" add their
 * own; BM and OW may give it to anyone who works leads in the branch. Fields of section 4.2.
 */
export function AddLeadForm({
  staffId,
  canAssign,
  branches,
  workspaces,
  countryCode,
  timeZone,
  ownersFor,
  submit,
}: {
  staffId: string;
  canAssign: boolean;
  branches: Option[];
  workspaces: Option[];
  countryCode: string;
  timeZone: string;
  ownersFor: (branchId: string) => Promise<Option[]>;
  submit: WithKey<(input: AddLeadInput) => Promise<LeadsResult<{ lead_id: string }>>>;
}) {
  const router = useRouter();
  const [branchId, setBranchId] = useState(branches[0]?.id ?? "");
  const [owners, setOwners] = useState<Option[]>([]);
  const [ownerId, setOwnerId] = useState(staffId);
  const [mobile, setMobile] = useState("");
  const [name, setName] = useState("");
  const [areaText, setAreaText] = useState("");
  const [pinCode, setPinCode] = useState("");
  const [workspaceId, setWorkspaceId] = useState("");
  const [source, setSource] = useState<LeadSource>("walk_in_enquiry");
  const [campaign, setCampaign] = useState("");
  const [notes, setNotes] = useState("");
  const [nextCall, setNextCall] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<LeadsErrorKey[]>([]);

  useEffect(() => {
    if (!canAssign || !branchId) return;
    let live = true;
    void readOrSay(ownersFor(branchId)).then((o) => {
      if (live && o) setOwners(o);
    });
    return () => {
      live = false;
    };
  }, [branchId, canAssign, ownersFor]);

  const digits = normalisePhone(mobile, countryCode);
  const mobileOk = isCompleteMobile(digits, countryCode);

  const save = async () => {
    if (!mobileOk) return setErrors(["mobile_invalid"]);
    const next = nextCall ? zonedToIso(nextCall, timeZone) : null;
    if (nextCall && !next) return setErrors(["next_call_invalid"]);
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(
      submit,
      "AddLeadForm.submit",
    )({
      branchId,
      ownerId: canAssign ? ownerId : null,
      mobile,
      name: name.trim() || null,
      areaText: areaText.trim() || null,
      pinCode: pinCode.trim() || null,
      workspaceId: workspaceId || null,
      source,
      campaignName: campaign.trim() || null,
      notes: notes.trim() || null,
      nextCallAt: next,
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    router.push(`/leads/${r.data.lead_id}`);
  };

  return (
    <div className="leads">
      <PageHeader title={t("leads.add.title")} breadcrumbs={[t("leads.mine.title")]} />
      <Card>
        <div className="leads-form">
          <Field
            label={t("leads.fields.mobile")}
            required
            error={mobile && !mobileOk ? t("leads.errors.mobile_invalid") : undefined}
          >
            <PhoneInput
              autoFocus
              value={mobile}
              defaultCode={countryCode}
              invalid={Boolean(mobile) && !mobileOk}
              onChange={setMobile}
            />
          </Field>
          <Field label={t("leads.fields.name")}>
            <Input value={name} maxLength={120} onChange={(e) => setName(e.target.value)} />
          </Field>
          <Field label={t("leads.fields.areaText")}>
            <Input value={areaText} maxLength={120} onChange={(e) => setAreaText(e.target.value)} />
          </Field>
          <Field label={t("leads.fields.pinCode")}>
            <Input value={pinCode} maxLength={10} onChange={(e) => setPinCode(e.target.value)} />
          </Field>
          <Field label={t("leads.fields.workspace")}>
            <Select
              value={workspaceId}
              onChange={(e) => setWorkspaceId(e.target.value)}
              options={[
                { value: "", label: t("leads.fields.noWorkspace") },
                ...workspaces.map((w) => ({ value: w.id, label: w.name })),
              ]}
            />
          </Field>
          <Field label={t("leads.fields.source")} required>
            <Select
              value={source}
              onChange={(e) => setSource(e.target.value as LeadSource)}
              options={LEAD_SOURCES.map((s) => ({ value: s, label: t(`leads.sources.${s}`) }))}
            />
          </Field>
          <Field label={t("leads.fields.campaign")}>
            <Input value={campaign} maxLength={120} onChange={(e) => setCampaign(e.target.value)} />
          </Field>
          {branches.length > 1 ? (
            <Field label={t("leads.fields.branch")} required>
              <Select
                value={branchId}
                onChange={(e) => setBranchId(e.target.value)}
                options={branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          ) : null}
          {canAssign ? (
            <Field label={t("leads.fields.owner")} required>
              <Select
                value={ownerId}
                onChange={(e) => setOwnerId(e.target.value)}
                options={(owners.some((o) => o.id === staffId)
                  ? owners
                  : [{ id: staffId, name: t("leads.add.me") }, ...owners]
                ).map((o) => ({
                  value: o.id,
                  label: o.id === staffId ? t("leads.add.me") : o.name,
                }))}
              />
            </Field>
          ) : null}
          <Field label={t("leads.fields.nextCall")} hint={t("leads.add.nextCallHint")}>
            <Input
              type="datetime-local"
              value={nextCall}
              onChange={(e) => setNextCall(e.target.value)}
            />
          </Field>
          <Field label={t("leads.fields.notes")}>
            <Input value={notes} maxLength={2000} onChange={(e) => setNotes(e.target.value)} />
          </Field>
        </div>
        <LeadsErrors errors={errors} />
        <div className="leads-actions">
          <Button variant="ghost" onClick={() => router.back()}>
            {t("leads.common.cancel")}
          </Button>
          <ActionButton
            variant="primary"
            busy={busy}
            disabled={!branchId}
            onAction={save}
            doneLabel={false}
          >
            {t("leads.add.save")}
          </ActionButton>
        </div>
      </Card>
    </div>
  );
}
