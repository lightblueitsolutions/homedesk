"use client";

import { useState } from "react";
import { ActionButton, Button, Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { useAddressSetup } from "@/core/address/AddressSetup";
import { shiftDay } from "@/core/regional/days";
import {
  AddressFields,
  addressProblems,
  cleanAddress,
  emptyAddress,
} from "@/modules/customers/components/AddressFields";
import { Field } from "@/modules/customers/components/Field";
import type { AddressInput } from "@/modules/customers/types";
import type { JobsErrorKey } from "../model";
import { ErrorList } from "./ErrorList";

/** Only what was changed: a part that is left out stays as it is. */
export interface RequestPatch {
  needsText?: string;
  requestedOn?: string;
  window?: string | null;
  addressId?: string;
  newAddress?: AddressInput;
}

/** The parts of an order that this window changes, as they stood when it was opened. */
export interface RequestParts {
  needs: string;
  on: string;
  window: string | null;
  addressId: string | null;
  landmark: string | null;
}

export interface SavedAddress {
  id: string;
  text: string;
}

const NEW = "new";

/**
 * What a Quick Entry left out, or a call that came later: the need, the day, the time window and
 * the address of an order can be filled in or corrected (Phase 1 section 7.3, DL-5419). The page
 * gives the address lists (AddressSetupProvider) and the customer word (CustomersProvider).
 */
export function EditRequestDialog({
  request: current,
  isAddressHidden = false,
  addresses,
  today,
  isDone,
  hasSlot = false,
  errors,
  onClose,
  onSave,
}: {
  request: RequestParts;
  /** The order has an address that this person may not see: it cannot be changed here. */
  isAddressHidden?: boolean;
  /** The saved addresses of the customer, the order's own included. */
  addresses: SavedAddress[];
  /** The company's day: an order may be asked for today or up to 14 days ahead. */
  today: string;
  /** A completed order keeps its day. */
  isDone: boolean;
  /** A booked time slot carries the day and the time; they change on the appointment card. */
  hasSlot?: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  /** What was changed, and what the window showed: a newer change by somebody else is not overwritten. */
  onSave: (patch: RequestPatch, seen: RequestParts) => Promise<unknown> | void;
}) {
  // The page behind may be read again while the window is open: it keeps what it was opened with.
  const [request] = useState(current);
  const setup = useAddressSetup();
  const [needs, setNeeds] = useState(request.needs);
  const [on, setOn] = useState(request.on);
  const [window_, setWindow] = useState(request.window ?? "");
  const [choice, setChoice] = useState(request.addressId ?? "");
  const [address, setAddress] = useState<AddressInput>(() => emptyAddress(setup.defaults));
  const [showProblems, setShowProblems] = useState(false);

  const lastDay = shiftDay(today, 14);
  const dayChanged = on !== request.on;
  const dayProblem = dayChanged && (!on || on < today || on > lastDay);
  const problems = choice === NEW ? addressProblems(address, true, setup.catalogue) : {};
  const patch: RequestPatch = {
    ...(needs.trim() !== request.needs.trim() ? { needsText: needs.trim() } : {}),
    ...(dayChanged ? { requestedOn: on } : {}),
    ...(window_.trim() !== (request.window ?? "").trim() ? { window: window_.trim() || null } : {}),
    ...(choice === NEW
      ? { newAddress: cleanAddress(address, setup.catalogue) }
      : choice && choice !== request.addressId
        ? { addressId: choice }
        : {}),
  };

  const submit = () => {
    if (!needs.trim() || dayProblem || Object.keys(problems).length) {
      setShowProblems(true);
      return;
    }
    return onSave(patch, request);
  };

  return (
    <Dialog
      open
      title={t("jobs.sheet.editRequest")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.common.close")}
          </Button>
          <ActionButton
            variant="primary"
            // A box still to be put right is not a save; after a real one the dialog closes.
            doneLabel={false}
            disabled={!Object.keys(patch).length}
            onAction={() => submit()}
          >
            {t("jobs.common.save")}
          </ActionButton>
        </div>
      }
    >
      <div className="app-stack">
        <Field
          label={t("jobs.entry.needs")}
          required
          error={showProblems && !needs.trim() ? t("jobs.errors.needs_required") : undefined}
        >
          <textarea
            className="cust-textarea"
            value={needs}
            maxLength={2000}
            rows={3}
            onChange={(e) => setNeeds(e.target.value)}
          />
        </Field>
        {hasSlot ? <p className="jobs-muted">{t("jobs.sheet.slotKeepsDay")}</p> : null}
        {isDone || hasSlot ? null : (
          <Field
            label={t("jobs.entry.requestedOn")}
            hint={t("jobs.entry.requestedOnHint")}
            error={showProblems && dayProblem ? t("jobs.errors.date_invalid") : undefined}
          >
            <Input
              type="date"
              min={today}
              max={lastDay}
              value={on}
              onChange={(e) => setOn(e.target.value)}
            />
          </Field>
        )}
        {hasSlot ? null : (
          <Field label={t("jobs.entry.window")} hint={t("jobs.entry.windowHint")}>
            <Input value={window_} maxLength={80} onChange={(e) => setWindow(e.target.value)} />
          </Field>
        )}
        {isAddressHidden ? null : (
          <Field
            label={t("jobs.entry.address")}
            hint={
              request.addressId && choice !== request.addressId
                ? t("jobs.sheet.addressMoves")
                : undefined
            }
          >
            <Select
              value={choice}
              onChange={(e) => setChoice(e.target.value)}
              options={[
                ...(request.addressId ? [] : [{ value: "", label: t("jobs.sheet.noAddress") }]),
                ...addresses.map((a) => ({ value: a.id, label: a.text })),
                { value: NEW, label: t("jobs.entry.newAddress") },
              ]}
            />
          </Field>
        )}
        {choice === NEW ? (
          <AddressFields
            value={address}
            onChange={setAddress}
            errors={showProblems ? problems : {}}
          />
        ) : null}
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}
