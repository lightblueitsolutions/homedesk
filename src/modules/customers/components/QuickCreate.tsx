"use client";

import { useEffect, useState } from "react";
import { ActionButton, Button, Dialog, Input, Select } from "@/core/ui";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { ExistingCustomerCard, MobileLookup } from "./MobileLookup";
import {
  AddressFields,
  addressProblems,
  cleanAddress,
  emptyAddress,
  isBlankAddress,
} from "./AddressFields";
import { useAddressSetup } from "@/core/address/AddressSetup";
import { errorText } from "./format";
import { isCompleteMobile, normalisePhone } from "../lib/phone";
import {
  SOURCES,
  type AddressInput,
  type BranchOption,
  type CustomerCard,
  type Source,
} from "../types";

/**
 * Quick create (Phase 1 section 6.1 "Add customer"): mobile first. A known number shows the
 * existing customer instead of the form, so no duplicate is made.
 */
type QuickCreateProps = {
  open: boolean;
  onClose: () => void;
  onDone: (customerId: string) => void;
};

export function QuickCreate(props: QuickCreateProps) {
  // Mounted only while open, so every opening starts with an empty form.
  return props.open ? <QuickCreateBody {...props} /> : null;
}

function QuickCreateBody({ open, onClose, onDone }: QuickCreateProps) {
  const { repo, viewer } = useCustomers();
  const t = useLabelled();
  const [mobile, setMobile] = useState("");
  const [card, setCard] = useState<CustomerCard | null>(null);
  const [name, setName] = useState("");
  const [source, setSource] = useState<Source>("phone");
  const [branchId, setBranchId] = useState("");
  const [branches, setBranches] = useState<BranchOption[]>([]);
  const setup = useAddressSetup();
  const [address, setAddress] = useState<AddressInput>(() => emptyAddress(setup.defaults));
  const [touched, setTouched] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    repo
      .branches()
      .then((b) => {
        setBranches(b);
        setBranchId((cur) => cur || b[0]?.id || "");
      })
      .catch(() => setBranches([]));
  }, [repo]);

  const digits = normalisePhone(mobile, viewer.countryCode);
  const mobileOk = isCompleteMobile(digits, viewer.countryCode);
  const addrProblems = addressProblems(address, false, setup.catalogue);
  const valid = mobileOk && name.trim().length > 0 && Object.keys(addrProblems).length === 0;

  const save = async () => {
    setTouched(true);
    if (!valid || card) return;
    setSaving(true);
    setError(null);
    try {
      const hasAddress = !isBlankAddress(address);
      const r = await repo.create({
        mobile: digits!,
        name: name.trim(),
        source,
        preferred_branch_id: branchId || null,
        address: hasAddress ? cleanAddress(address, setup.catalogue) : null,
      });
      onDone(r.id);
    } catch (e) {
      setError(errorText(e));
    } finally {
      setSaving(false);
    }
  };

  return (
    <Dialog
      open={open}
      onClose={onClose}
      title={t("customers.create.title")}
      description={t("customers.create.description")}
      footer={
        <div className="cust-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("customers.common.cancel")}
          </Button>
          {card ? (
            <Button variant="primary" onClick={() => onDone(card.id)}>
              {t("customers.lookup.open")}
            </Button>
          ) : (
            <ActionButton busy={saving} variant="primary" onAction={save} doneLabel={false}>
              {t("customers.create.save")}
            </ActionButton>
          )}
        </div>
      }
    >
      <div className="cust-form">
        <MobileLookup value={mobile} onChange={setMobile} onFound={setCard} autoFocus />
        {touched && !mobileOk ? (
          <p className="cust-error">{t("customers.create.errors.mobile")}</p>
        ) : null}
        {card ? (
          <ExistingCustomerCard card={card} />
        ) : (
          <>
            <div className="cust-form-grid">
              <div className="cust-span-2">
                <Field
                  label={t("customers.fields.name")}
                  required
                  error={touched && !name.trim() ? t("customers.create.errors.name") : undefined}
                >
                  <Input
                    value={name}
                    maxLength={120}
                    autoComplete="off"
                    onChange={(e) => setName(e.target.value)}
                  />
                </Field>
              </div>
              <Field label={t("customers.fields.source")} required>
                <Select
                  value={source}
                  onChange={(e) => setSource(e.target.value as Source)}
                  options={SOURCES.filter((s) => s !== "import").map((s) => ({
                    value: s,
                    label: t(`customers.sources.${s}`),
                  }))}
                />
              </Field>
              <Field label={t("customers.fields.preferredBranch")}>
                <Select
                  value={branchId}
                  onChange={(e) => setBranchId(e.target.value)}
                  options={branches.map((b) => ({ value: b.id, label: b.name }))}
                />
              </Field>
            </div>
            <h3 className="cust-subhead">{t("customers.create.addressTitle")}</h3>
            <AddressFields
              value={address}
              onChange={setAddress}
              errors={touched ? addrProblems : {}}
            />
          </>
        )}
        {error ? (
          <p className="cust-error" role="alert">
            {error}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}
