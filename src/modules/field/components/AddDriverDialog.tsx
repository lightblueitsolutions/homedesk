"use client";

import { useState } from "react";
import { t } from "@/core/i18n";
import { isValidPhone } from "@/core/phone";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { ActionButton, Button, Dialog, Field, Input } from "@/core/ui";
import type { DispatchOptions, FieldErrorKey } from "../model";
import { postField } from "./client";

type NewDriver = DispatchOptions["external_drivers"][number];

/**
 * An outside driver who is not in the list yet, added while sending out an order (Phase 1 section 8.2,
 * DL-5926). A mobile that is there already is not added again: the person chooses that driver.
 */
export function AddDriverDialog({
  jobId,
  countryCode,
  onClose,
  onChoose,
  onAdded,
}: {
  jobId: string;
  countryCode: string;
  onClose: () => void;
  onChoose: (driver: NewDriver) => void;
  onAdded: (driver: NewDriver) => void;
}) {
  const [name, setName] = useState("");
  const [phone, setPhone] = useState("");
  const [vehicle, setVehicle] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<FieldErrorKey | null>(null);
  const [known, setKnown] = useState<NewDriver | null>(null);
  const exists = error === "driver_exists";

  const save = async () => {
    setBusy(true);
    setError(null);
    const r = await postField<{ driver: NewDriver }>("add_driver", {
      jobId,
      name,
      phone,
      vehicleNumber: vehicle,
    });
    setBusy(false);
    if (r.ok) return onAdded(r.data.driver);
    setKnown(r.driver ?? null);
    setError(r.error);
  };

  return (
    <Dialog
      open
      title={t("field.dispatch.addDriver")}
      description={t("field.dispatch.addDriverHint")}
      onClose={onClose}
      footer={
        <div className="field-dialog-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("field.dispatch.addCancel")}
          </Button>
          {exists && known ? (
            <Button variant="primary" onClick={() => onChoose(known)}>
              {t("field.dispatch.chooseKnown", { name: known.name })}
            </Button>
          ) : null}
          {exists ? null : (
            <ActionButton
              variant="primary"
              busy={busy}
              disabled={name.trim().length < 2 || !isValidPhone(phone) || vehicle.trim().length < 4}
              onAction={save}
              doneLabel={false}
            >
              {t("field.dispatch.addDriver")}
            </ActionButton>
          )}
        </div>
      }
    >
      <div className="dispatch-form">
        {error ? (
          <p className="field-note field-note--error" role="alert">
            {exists
              ? known
                ? t("field.dispatch.driverKnown", { name: known.name })
                : t("field.dispatch.driverKnownElsewhere")
              : t(`field.errors.${error}`)}
          </p>
        ) : null}
        <Field label={t("field.dispatch.driverName")} required id="dp-new-name">
          <Input
            id="dp-new-name"
            value={name}
            maxLength={120}
            onChange={(e) => setName(e.target.value)}
          />
        </Field>
        <Field label={t("field.dispatch.driverMobile")} required id="dp-new-mobile">
          <PhoneInput
            id="dp-new-mobile"
            value={phone}
            defaultCode={countryCode}
            onChange={(v) => {
              setPhone(v);
              // Another number: what was said about the last one no longer holds.
              setError(null);
              setKnown(null);
            }}
          />
        </Field>
        <Field label={t("field.dispatch.driverVehicle")} required id="dp-new-vehicle">
          <Input
            id="dp-new-vehicle"
            value={vehicle}
            maxLength={20}
            autoCapitalize="characters"
            onChange={(e) => setVehicle(e.target.value)}
          />
        </Field>
      </div>
    </Dialog>
  );
}
