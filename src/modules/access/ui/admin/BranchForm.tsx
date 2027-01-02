"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Input, Select, Toggle, ToggleList } from "@/core/ui";
import { coordsFromMapLink } from "@/modules/customers/lib/mapLink";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import {
  branchCodeFits,
  BRANCH_CODE_MAX,
  type AdminErrorKey,
  type AdminResult,
} from "../../admin-model";
import type { BranchInput } from "../../server/admin-actions";
import type { BranchDetail } from "../../server/admin-data";
import { AddressForm } from "@/core/address/AddressForm";
import { useAddressSetup } from "@/core/address/AddressSetup";
import {
  addressProblems,
  cleanAddress,
  emptyAddress,
  isAddressProblem,
  PROBLEM_FIELD,
  type AddressField,
  type AddressParts,
  type AddressProblem,
} from "@/core/address/model";
import { SHORT_NAME_MAX, shortNameFrom } from "@/core/branch/names";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

const CAN = ["cancel_approver", "completed_editor", "cash_receiver", "day_closer"] as const;

/**
 * Branch detail (Phase 1 section 4.5). The Owner edits every field; a branch manager edits the
 * address, map link, pin code, phone and Google review link of their branch, and the in-charge of
 * a child of their branch. The database applies the same rule.
 */
export function BranchForm({
  initial,
  isOwner,
  mayChooseInCharge,
  defaultTradeName,
  parents,
  workspaces,
  managerCandidates,
  staff,
  save,
  phoneCode,
}: {
  initial: BranchDetail | null;
  isOwner: boolean;
  mayChooseInCharge: boolean;
  defaultTradeName: string;
  parents: Array<{ id: string; name: string }>;
  workspaces: Array<{ id: string; name: string; isActive: boolean }>;
  managerCandidates: Array<{ id: string; name: string }>;
  staff: Array<{ id: string; name: string }>;
  /** The company's branch ID format (standard 3.6). */
  save: WithKey<(input: BranchInput) => Promise<AdminResult<{ branch_id: string }>>>;
  /** The branch's, else the company's phone country code (standard 12.4). */
  phoneCode: string;
}) {
  const router = useRouter();
  const isNew = initial === null;
  const [v, setV] = useState({
    name: initial?.name ?? "",
    tradeName: initial?.tradeName ?? defaultTradeName,
    typeLabel: initial?.typeLabel ?? t("access.admin.branches.defaultType"),
    parentBranchId: initial?.parentBranchId ?? "",
    mapLink: initial?.mapLink ?? "",
    phone: initial?.phone ?? "",
    googleReviewLink: initial?.googleReviewLink ?? "",
    isActive: initial?.isActive ?? true,
    inChargeStaffId: initial?.inChargeStaffId ?? "",
    branchCode: initial?.branchCode ?? "",
    contactEmail: initial?.contactEmail ?? "",
    headStaffId: initial?.headStaffId ?? "",
    shortName: initial?.shortName ?? "",
  });
  // A new location's short name follows its name until somebody types one (standard 3.3).
  const [shortTyped, setShortTyped] = useState(!isNew);
  const setup = useAddressSetup();
  const [addr, setAddr] = useState<AddressParts>(
    () => initial?.addressParts ?? emptyAddress(setup.defaults),
  );
  // Saved before addresses had parts: the whole old address is in line 1 and there is no city.
  const legacyAddress = !!initial && !initial.addressParts.city;
  const [addrErrors, setAddrErrors] = useState<Partial<Record<AddressField, AddressProblem>>>({});
  const [ws, setWs] = useState<string[]>(initial?.workspaceIds ?? []);
  const [mgrs, setMgrs] = useState<string[]>(initial?.managers.map((m) => m.staffId) ?? []);
  const [cmp, setCmp] = useState<string[]>(
    initial?.managers.filter((m) => m.maySeeComparisons).map((m) => m.staffId) ?? [],
  );
  const [can, setCan] = useState<string[]>(initial?.inChargeCan ?? []);
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const owner = isOwner;
  const isChild = Boolean(v.parentBranchId);
  const toggle = (list: string[], id: string, on: boolean) =>
    on ? [...new Set([...list, id])] : list.filter((x) => x !== id);
  const nameOf = new Map([...managerCandidates, ...staff].map((s) => [s.id, s.name]));

  const submit = async () => {
    setErrors([]);
    setSaved(false);
    const problems = addressProblems(addr, setup.catalogue);
    setAddrErrors(problems);
    if (Object.keys(problems).length) return;
    setBusy(true);
    const r = await keyedAnswer(
      save,
      "BranchForm.save",
    )({
      branchId: initial?.id ?? null,
      ...v,
      address: cleanAddress(addr, setup.catalogue),
      parentBranchId: v.parentBranchId || null,
      inChargeStaffId: isChild && v.inChargeStaffId ? v.inChargeStaffId : null,
      workspaceIds: ws,
      managerIds: mgrs,
      comparisonManagerIds: cmp.filter((c) => mgrs.includes(c)),
      inChargeCan: isChild ? can : [],
      ...(owner
        ? {
            headStaffId: v.headStaffId || null,
            // A new one that nobody typed: the database fills it in, with a number when it is taken.
            shortName: isNew && !shortTyped ? "" : v.shortName,
          }
        : { headStaffId: undefined, branchCode: undefined, shortName: undefined }),
    });
    setBusy(false);
    if (!r.ok) {
      // An address refusal shows beside its field; the rest at the top.
      const fieldErrors: Partial<Record<AddressField, AddressProblem>> = {};
      for (const e of r.errors) if (isAddressProblem(e)) fieldErrors[PROBLEM_FIELD[e]] = e;
      setAddrErrors(fieldErrors);
      setErrors(r.errors.filter((e) => !isAddressProblem(e)));
      return;
    }
    if (isNew) router.push(`/branches/${r.data.branch_id}`);
    else {
      setSaved(true);
      router.refresh();
    }
  };

  const text = (
    key: keyof typeof v,
    label: string,
    opts: {
      owner?: boolean;
      hint?: string;
      max: number;
      type?: string;
      inputMode?: "numeric" | "url" | "tel";
    },
  ) => (
    <Field label={label} hint={opts.hint}>
      <Input
        value={String(v[key])}
        maxLength={opts.max}
        type={opts.type ?? "text"}
        inputMode={opts.inputMode}
        disabled={opts.owner ? !owner : false}
        onChange={(e) => setV({ ...v, [key]: e.target.value })}
      />
    </Field>
  );

  return (
    <form
      className="app-stack"
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      {!owner ? <p className="adm-note">{t("access.admin.branches.managerNote")}</p> : null}
      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.branches.detailsTitle")}</h2>
        <div className="adm-grid">
          <Field label={t("access.admin.branches.name")}>
            <Input
              value={v.name}
              maxLength={80}
              disabled={!owner}
              onChange={(e) => {
                const name = e.target.value;
                setV({ ...v, name, ...(shortTyped ? {} : { shortName: shortNameFrom(name) }) });
              }}
            />
          </Field>
          <Field
            label={t("access.admin.branches.shortName")}
            hint={t("access.admin.branches.shortNameHint")}
          >
            <Input
              value={v.shortName}
              maxLength={SHORT_NAME_MAX}
              disabled={!owner}
              onChange={(e) => {
                setShortTyped(e.target.value !== "");
                setV({ ...v, shortName: e.target.value });
              }}
            />
          </Field>
          {text("tradeName", t("access.admin.branches.tradeName"), {
            owner: true,
            max: 120,
            hint: t("access.admin.branches.tradeNameHint"),
          })}
          {text("typeLabel", t("access.admin.branches.typeLabel"), {
            owner: true,
            max: 40,
            hint: t("access.admin.branches.typeLabelHint"),
          })}
          <Field
            label={t("access.admin.branches.parent")}
            hint={t("access.admin.branches.parentHint")}
          >
            <Select
              value={v.parentBranchId}
              disabled={!owner}
              onChange={(e) => setV({ ...v, parentBranchId: e.target.value })}
              options={[
                { value: "", label: t("access.admin.branches.noParent") },
                ...parents
                  .filter((p) => p.id !== initial?.id)
                  .map((p) => ({ value: p.id, label: p.name })),
              ]}
            />
          </Field>
        </div>
        <div className="adm-grid">
          <Field
            label={t("access.admin.branches.code")}
            hint={
              v.branchCode && !branchCodeFits(v.branchCode)
                ? t("access.admin.branches.codeMismatch")
                : t(isNew ? "access.admin.branches.codeHintNew" : "access.admin.branches.codeHint")
            }
          >
            <Input
              value={v.branchCode}
              maxLength={BRANCH_CODE_MAX}
              disabled={!owner}
              autoCapitalize="characters"
              onChange={(e) => setV({ ...v, branchCode: e.target.value.toUpperCase() })}
            />
          </Field>
          <Field label={t("access.admin.branches.contactEmail")} required>
            <Input
              value={v.contactEmail}
              maxLength={254}
              type="email"
              inputMode="email"
              autoComplete="off"
              onChange={(e) => setV({ ...v, contactEmail: e.target.value })}
            />
          </Field>
          <Field label={t("access.admin.branches.head")} hint={t("access.admin.branches.headHint")}>
            <Select
              value={v.headStaffId}
              disabled={!owner}
              onChange={(e) => setV({ ...v, headStaffId: e.target.value })}
              options={[
                { value: "", label: t("access.admin.branches.noHead") },
                ...staff.map((s) => ({ value: s.id, label: s.name })),
                // A head who has since been disabled stays shown until someone else is chosen.
                ...(initial?.headStaffId && !staff.some((s) => s.id === initial.headStaffId)
                  ? [{ value: initial.headStaffId, label: t("access.admin.branches.formerHead") }]
                  : []),
              ]}
            />
          </Field>
        </div>
        <div className="adm-grid">
          <Field label={t("access.admin.branches.phone")} required>
            <PhoneInput
              value={v.phone}
              defaultCode={phoneCode}
              onChange={(phone) => setV({ ...v, phone })}
            />
          </Field>
          {text("mapLink", t("access.admin.branches.mapLink"), {
            max: 500,
            type: "url",
            inputMode: "url",
            hint: t("access.admin.branches.mapLinkHint"),
          })}
          {text("googleReviewLink", t("access.admin.branches.reviewLink"), {
            max: 500,
            type: "url",
            inputMode: "url",
          })}
        </div>
        {initial ? (
          <p className="adm-muted">
            {initial.latitude === null || initial.longitude === null
              ? t("access.admin.branches.locationUnknown")
              : t(
                  initial.locationSource === "map_link" || coordsFromMapLink(initial.mapLink)
                    ? "access.admin.branches.locationFromLink"
                    : "access.admin.branches.locationFromPin",
                  { lat: initial.latitude.toFixed(5), lng: initial.longitude.toFixed(5) },
                )}
          </p>
        ) : null}
        {owner && !isNew ? (
          <Toggle
            checked={v.isActive}
            onChange={(on) => setV({ ...v, isActive: on })}
            label={t("access.admin.branches.active")}
            hint={t("access.admin.branches.activeHint")}
          />
        ) : null}
      </section>

      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.branches.addressTitle")}</h2>
        <AddressForm
          value={addr}
          onChange={setAddr}
          errors={addrErrors}
          legacy={legacyAddress && addr.line1 === initial?.addressParts.line1}
        />
      </section>

      {owner ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.admin.branches.workspacesTitle")}</h2>
          <p className="adm-muted">{t("access.admin.branches.workspacesHint")}</p>
          <ToggleList
            showBulk={workspaces.length > 3}
            items={workspaces
              .filter((w) => w.isActive || ws.includes(w.id))
              .map((w) => ({ id: w.id, label: w.name, checked: ws.includes(w.id) }))}
            onChange={(id, on) => setWs((cur) => toggle(cur, id, on))}
            onSetAll={(on) =>
              setWs(on ? workspaces.filter((w) => w.isActive).map((w) => w.id) : [])
            }
          />
        </section>
      ) : null}

      {owner ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.admin.branches.managersTitle")}</h2>
          {managerCandidates.length === 0 ? (
            <p className="adm-muted">{t("access.admin.branches.noManagers")}</p>
          ) : (
            <ToggleList
              showBulk={false}
              items={managerCandidates.map((m) => ({
                id: m.id,
                label: m.name,
                checked: mgrs.includes(m.id),
              }))}
              onChange={(id, on) => {
                setMgrs((cur) => toggle(cur, id, on));
                if (!on) setCmp((cur) => cur.filter((x) => x !== id));
              }}
            />
          )}
          {mgrs.length > 0 ? (
            <>
              <h3 className="adm-panel__title">{t("access.admin.branches.comparisonsTitle")}</h3>
              <p className="adm-muted">{t("access.admin.branches.comparisonsHint")}</p>
              <ToggleList
                showBulk={false}
                items={mgrs.map((id) => ({
                  id,
                  label: nameOf.get(id) ?? id,
                  checked: cmp.includes(id),
                }))}
                onChange={(id, on) => setCmp((cur) => toggle(cur, id, on))}
              />
            </>
          ) : null}
        </section>
      ) : null}

      {isChild && (owner || mayChooseInCharge) ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.admin.branches.inChargeTitle")}</h2>
          <Field label={t("access.admin.branches.inCharge")}>
            <Select
              value={v.inChargeStaffId}
              onChange={(e) => setV({ ...v, inChargeStaffId: e.target.value })}
              options={[
                { value: "", label: t("access.admin.branches.noInCharge") },
                ...staff.map((s) => ({ value: s.id, label: s.name })),
              ]}
            />
          </Field>
          {owner ? (
            <>
              <p className="adm-muted">{t("access.admin.branches.inChargeCanHint")}</p>
              <ToggleList
                showBulk={false}
                items={CAN.map((c) => ({
                  id: c,
                  label: t(`access.admin.branches.can.${c}`),
                  checked: can.includes(c),
                }))}
                onChange={(id, on) => setCan((cur) => toggle(cur, id, on))}
              />
            </>
          ) : null}
        </section>
      ) : null}

      <Errors errors={errors} />
      <div className="adm-buttons">
        <ActionButton busy={busy} done={saved} variant="primary" type="submit">
          {isNew ? t("access.admin.branches.addSubmit") : t("access.admin.save")}
        </ActionButton>
        <Link className="adm-link-button adm-link-button--secondary" href="/branches">
          {t("access.admin.branches.back")}
        </Link>
      </div>
    </form>
  );
}
