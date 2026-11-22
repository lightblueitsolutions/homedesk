"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { Button, Dialog, Input, PageHeader, Select, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { ExistingCustomerCard, MobileLookup } from "@/modules/customers/components/MobileLookup";
import {
  AddressFields,
  addressProblems,
  cleanAddress,
  emptyAddress,
} from "@/modules/customers/components/AddressFields";
import { Field } from "@/modules/customers/components/Field";
import type { AddressInput, CustomerCard, Viewer } from "@/modules/customers/types";
import {
  DEFER_REASONS,
  ORDER_SOURCES,
  type BranchOption,
  type DuplicateJob,
  type JobsErrorKey,
  type JobsResult,
  type WorkspaceOption,
} from "../model";
import { DuplicateWarning } from "./DuplicateWarning";
import { ErrorList } from "./ErrorList";

export interface EntryPayload {
  branchId: string;
  workspaceIds: string[];
  mobile: string | null;
  isNumberPending: boolean;
  customerName: string | null;
  addressId: string | null;
  newAddress: AddressInput | null;
  isAtCustomerHome: boolean;
  orderSource: string;
  requestedOn: string | null;
  requestedWindow: string | null;
  needsText: string;
  isDeferred: boolean;
  deferReason: string | null;
  deferReasonText: string | null;
  deferOffer: string | null;
  callBackOn: string | null;
  /** Given when staff continue past the duplicate warning. */
  duplicateReason?: string | null;
}

type Created = { jobs: Array<{ id: string; job_number: string }> };

/** Seconds the "this makes a trip" warning keeps Continue switched off, so it is read. */
const TRIP_WARNING_SECONDS = 5;

/**
 * First entry (Ibrahim's flow, step 1): one quick form for reception. The mobile number finds an
 * existing customer at once (the customers module's own lookup, through its permission-checked
 * /api/customers door), so no duplicates are made and
 * none of the customer's details are copied onto the job.
 */
export function FirstEntryForm(props: {
  branches: BranchOption[];
  workspaces: WorkspaceOption[];
  initialWorkspaceId: string | null;
  today: string;
  lastDay: string;
  viewer: Viewer;
  submit: (input: EntryPayload) => Promise<JobsResult<Created>>;
}) {
  return (
    <CustomersProvider viewer={props.viewer}>
      <EntryForm {...props} />
    </CustomersProvider>
  );
}

function EntryForm({
  branches,
  workspaces,
  initialWorkspaceId,
  today,
  lastDay,
  submit,
}: Parameters<typeof FirstEntryForm>[0]) {
  const router = useRouter();
  const [branchId, setBranchId] = useState(branches[0]?.id ?? "");
  const offered = workspaces.filter((w) => w.branchIds.includes(branchId));
  const [chosen, setChosen] = useState<string[]>(
    initialWorkspaceId ? [initialWorkspaceId] : offered.length === 1 ? [offered[0]!.id] : [],
  );
  const [mobile, setMobile] = useState("");
  const [numberPending, setNumberPending] = useState(false);
  const [card, setCard] = useState<CustomerCard | null>(null);
  const [name, setName] = useState("");
  const [addressId, setAddressId] = useState<string>("");
  const [address, setAddress] = useState<AddressInput>(emptyAddress());
  const [atHome, setAtHome] = useState(true);
  const [source, setSource] = useState<string>("phone");
  const [requestedOn, setRequestedOn] = useState(today);
  const [window_, setWindow] = useState("");
  const [needs, setNeeds] = useState("");
  const [deferred, setDeferred] = useState(false);
  const [deferReason, setDeferReason] = useState<string>("customer_not_ready");
  const [deferText, setDeferText] = useState("");
  const [deferOffer, setDeferOffer] = useState("");
  const [callBack, setCallBack] = useState(today);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [tripWarning, setTripWarning] = useState(false);
  const [duplicates, setDuplicates] = useState<DuplicateJob[]>([]);
  const [showProblems, setShowProblems] = useState(false);

  // Workspaces not offered at the chosen branch are switched off.
  const changeBranch = (id: string) => {
    setBranchId(id);
    setChosen((c) =>
      c.filter((w) => workspaces.some((x) => x.id === w && x.branchIds.includes(id))),
    );
  };

  // A found customer's default address is chosen; a new number starts a new address.
  const found = (next: CustomerCard | null) => {
    setCard(next);
    const def = next?.addresses.find((a) => a.is_default) ?? next?.addresses[0];
    setAddressId(def?.id ?? "");
  };

  const chosenWs = offered.filter((w) => chosen.includes(w.id));
  const needsAddress = chosenWs.some((w) => w.type === "product_delivery") || atHome;
  const hasService = chosenWs.some((w) => w.type === "service");
  const usingNewAddress = !addressId;
  const addrProblems = usingNewAddress ? addressProblems(address, needsAddress) : {};
  const nameMissing = (numberPending || !card) && !name.trim();

  const payload = (): EntryPayload => ({
    branchId,
    workspaceIds: chosen,
    mobile: numberPending ? null : mobile.replace(/[^\d+]/g, ""),
    isNumberPending: numberPending,
    customerName: name.trim() || null,
    addressId: addressId || null,
    newAddress:
      usingNewAddress && (address.address_text.trim() || address.pin_code)
        ? cleanAddress(address)
        : null,
    isAtCustomerHome: atHome,
    orderSource: source,
    requestedOn,
    requestedWindow: window_.trim() || null,
    needsText: needs.trim(),
    isDeferred: deferred,
    deferReason: deferred ? deferReason : null,
    deferReasonText: deferred ? deferText.trim() || null : null,
    deferOffer: deferred ? deferOffer.trim() || null : null,
    callBackOn: deferred ? callBack : null,
  });

  const send = async (duplicateReason: string | null = null) => {
    setTripWarning(false);
    setBusy(true);
    setErrors([]);
    const r = await submit({ ...payload(), duplicateReason });
    setBusy(false);
    if (!r.ok) {
      // Duplicate guard: show the open job(s) and let staff continue with a reason.
      if (r.duplicates?.length) setDuplicates(r.duplicates);
      else setErrors(r.errors);
      return;
    }
    setDuplicates([]);
    const first = r.data.jobs[0];
    if (first) router.push(`/jobs/${first.id}?created=${r.data.jobs.length}`);
  };

  const save = () => {
    setShowProblems(true);
    if (Object.keys(addrProblems).length || nameMissing || !needs.trim() || !chosen.length) return;
    if (chosen.length > 1) setTripWarning(true);
    else void send();
  };

  return (
    <div className="app-stack jobs-entry">
      <PageHeader title={t("jobs.entry.title")} breadcrumbs={[t("jobs.nav.group")]} />
      <form
        className="jobs-entry__form"
        onSubmit={(e) => {
          e.preventDefault();
          save();
        }}
      >
        <section className="jobs-panel" aria-labelledby="entry-where">
          <h2 id="entry-where" className="jobs-panel__title">
            {t("jobs.entry.where")}
          </h2>
          {branches.length > 1 ? (
            <Field label={t("jobs.entry.branch")} required>
              <Select
                value={branchId}
                onChange={(e) => changeBranch(e.target.value)}
                options={branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          ) : null}
          <p className="jobs-muted">{t("jobs.entry.workspacesHint")}</p>
          <ToggleList
            showBulk={false}
            items={offered.map((w) => ({
              id: w.id,
              label: w.name,
              checked: chosen.includes(w.id),
            }))}
            onChange={(id, on) => setChosen((c) => (on ? [...c, id] : c.filter((x) => x !== id)))}
          />
          {showProblems && !chosen.length ? (
            <p className="jobs-field-error">{t("jobs.errors.workspace_required")}</p>
          ) : null}
        </section>

        <section className="jobs-panel" aria-labelledby="entry-who">
          <h2 id="entry-who" className="jobs-panel__title">
            {t("jobs.entry.who")}
          </h2>
          <Toggle
            checked={numberPending}
            onChange={(v) => {
              setNumberPending(v);
              if (v) found(null);
            }}
            label={t("jobs.entry.numberPending")}
            hint={t("jobs.entry.numberPendingHint")}
          />
          {numberPending ? null : (
            <MobileLookup value={mobile} onChange={setMobile} onFound={found} autoFocus />
          )}
          {card && !numberPending ? <ExistingCustomerCard card={card} /> : null}
          {numberPending || !card ? (
            <Field
              label={t("jobs.entry.customerName")}
              required
              error={showProblems && nameMissing ? t("jobs.errors.name_required") : undefined}
            >
              <Input value={name} maxLength={120} onChange={(e) => setName(e.target.value)} />
            </Field>
          ) : null}
        </section>

        <section className="jobs-panel" aria-labelledby="entry-address">
          <h2 id="entry-address" className="jobs-panel__title">
            {t("jobs.entry.addressTitle")}
          </h2>
          {hasService ? (
            <Toggle
              checked={atHome}
              onChange={setAtHome}
              label={t("jobs.entry.atHome")}
              hint={t("jobs.entry.atHomeHint")}
            />
          ) : null}
          {card && card.addresses.length && !numberPending ? (
            <Field label={t("jobs.entry.address")}>
              <Select
                value={addressId}
                onChange={(e) => setAddressId(e.target.value)}
                options={[
                  ...card.addresses.map((a) => ({
                    value: a.id,
                    label: `${a.address_text}${a.pin_code ? ` · ${a.pin_code}` : ""}`,
                  })),
                  { value: "", label: t("jobs.entry.newAddress") },
                ]}
              />
            </Field>
          ) : null}
          {usingNewAddress && (needsAddress || address.address_text) ? (
            <AddressFields
              value={address}
              onChange={setAddress}
              errors={showProblems ? addrProblems : {}}
            />
          ) : null}
          {!needsAddress ? <p className="jobs-muted">{t("jobs.entry.noAddressNeeded")}</p> : null}
        </section>

        <section className="jobs-panel" aria-labelledby="entry-what">
          <h2 id="entry-what" className="jobs-panel__title">
            {t("jobs.entry.what")}
          </h2>
          <Field
            label={t("jobs.entry.needs")}
            required
            hint={t("jobs.entry.needsHint")}
            error={showProblems && !needs.trim() ? t("jobs.errors.needs_required") : undefined}
          >
            <textarea
              className="cust-textarea"
              rows={3}
              maxLength={2000}
              value={needs}
              onChange={(e) => setNeeds(e.target.value)}
            />
          </Field>
          <div className="cust-form-grid">
            <Field label={t("jobs.entry.requestedOn")} hint={t("jobs.entry.requestedOnHint")}>
              <Input
                type="date"
                min={today}
                max={lastDay}
                value={requestedOn}
                onChange={(e) => setRequestedOn(e.target.value)}
              />
            </Field>
            <Field label={t("jobs.entry.window")} hint={t("jobs.entry.windowHint")}>
              <Input value={window_} maxLength={80} onChange={(e) => setWindow(e.target.value)} />
            </Field>
            <Field label={t("jobs.entry.source")}>
              <Select
                value={source}
                onChange={(e) => setSource(e.target.value)}
                options={ORDER_SOURCES.map((s) => ({ value: s, label: t(`jobs.source.${s}`) }))}
              />
            </Field>
          </div>
          <Toggle
            checked={deferred}
            onChange={setDeferred}
            label={t("jobs.entry.deferred")}
            hint={t("jobs.entry.deferredHint")}
          />
          {deferred ? (
            <div className="cust-form-grid">
              <Field label={t("jobs.entry.deferReason")} required>
                <Select
                  value={deferReason}
                  onChange={(e) => setDeferReason(e.target.value)}
                  options={DEFER_REASONS.map((r) => ({ value: r, label: t(`jobs.defer.${r}`) }))}
                />
              </Field>
              <Field label={t("jobs.entry.callBackOn")} required>
                <Input
                  type="date"
                  min={today}
                  value={callBack}
                  onChange={(e) => setCallBack(e.target.value)}
                />
              </Field>
              <Field label={t("jobs.entry.deferText")}>
                <Input
                  value={deferText}
                  maxLength={300}
                  onChange={(e) => setDeferText(e.target.value)}
                />
              </Field>
              <Field label={t("jobs.entry.deferOffer")}>
                <Input
                  value={deferOffer}
                  maxLength={300}
                  onChange={(e) => setDeferOffer(e.target.value)}
                />
              </Field>
            </div>
          ) : null}
        </section>

        <ErrorList errors={errors} />
        {duplicates.length ? (
          <DuplicateWarning
            duplicates={duplicates}
            busy={busy}
            onBack={() => setDuplicates([])}
            onContinue={(reason) => void send(reason)}
          />
        ) : null}
        <div className="jobs-actions jobs-actions--end">
          <Button variant="ghost" onClick={() => router.back()}>
            {t("jobs.common.cancel")}
          </Button>
          <Button variant="primary" type="submit" disabled={busy}>
            {busy ? t("jobs.common.saving") : t("jobs.entry.save")}
          </Button>
        </div>
      </form>

      {tripWarning ? (
        <TripWarning
          count={chosen.length}
          onBack={() => setTripWarning(false)}
          onContinue={() => void send()}
        />
      ) : null}
    </div>
  );
}

/** More than one workspace makes one trip with one job each; Continue waits 5 seconds. */
function TripWarning({
  count,
  onBack,
  onContinue,
}: {
  count: number;
  onBack: () => void;
  onContinue: () => void;
}) {
  const [left, setLeft] = useState(TRIP_WARNING_SECONDS);
  useEffect(() => {
    if (left <= 0) return;
    const id = window.setTimeout(() => setLeft((n) => n - 1), 1000);
    return () => window.clearTimeout(id);
  }, [left]);
  return (
    <Dialog
      open
      title={t("jobs.entry.tripTitle")}
      description={t("jobs.entry.tripBody", { count })}
      onClose={onBack}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onBack}>
            {t("jobs.entry.tripBack")}
          </Button>
          <Button variant="primary" disabled={left > 0} onClick={onContinue}>
            {left > 0 ? t("jobs.entry.tripWait", { seconds: left }) : t("jobs.entry.tripContinue")}
          </Button>
        </div>
      }
    />
  );
}
