"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Card, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { Field } from "@/modules/customers/components/Field";
import type {
  NewCustomerReward,
  Promoter,
  PromotersPage,
  ReferralResult,
  ReferralSettings,
  VoucherChoice,
} from "../model";
import { ReferralErrors, Segmented, useAction } from "./shared";
import "./referrals.css";
import { displayPhone } from "@/core/phone";

export interface ReferralSettingsActions {
  save: WithKey<
    (input: {
      isOn: boolean;
      referrerPoints: string;
      newCustomerReward: NewCustomerReward;
      newCustomerPoints: string;
      newCustomerVoucherId: string | null;
      promoterPay: string;
    }) => Promise<ReferralResult<ReferralSettings>>
  >;
  savePromoter: WithKey<
    (input: {
      id?: string | null;
      staffId?: string | null;
      name?: string;
      mobile?: string;
      isActive?: boolean;
    }) => Promise<ReferralResult<Promoter>>
  >;
}

/**
 * Referral settings (Phase 3 section 7): the company switch, the points for the referring and the
 * new customer, the promoter pay per new customer, and the promoters list. "Manage loyalty
 * settings" (the Owner by default) changes them; the database checks again.
 */
export function ReferralSettingsScreen({
  settings,
  promoters,
  vouchers,
  isLoyaltyOn,
  currency,
  canEdit,
  actions,
  countryCode,
}: {
  /** The company's phone country code for the promoter's number (standard 12.4). */
  countryCode: string;
  settings: ReferralSettings;
  promoters: PromotersPage | null;
  vouchers: VoucherChoice[];
  isLoyaltyOn: boolean;
  currency: string;
  canEdit: boolean;
  actions: ReferralSettingsActions;
}) {
  const [isOn, setIsOn] = useState(settings.is_referrals_on);
  const [points, setPoints] = useState(String(Number(settings.referrer_reward_points)));
  const [reward, setReward] = useState<NewCustomerReward>(settings.new_customer_reward);
  const [voucherId, setVoucherId] = useState(settings.new_customer_voucher_id ?? "");
  const [newPoints, setNewPoints] = useState(
    settings.new_customer_reward_points ? String(Number(settings.new_customer_reward_points)) : "",
  );
  const [pay, setPay] = useState(
    settings.promoter_pay_amount ? String(Number(settings.promoter_pay_amount)) : "",
  );
  const [saved, setSaved] = useState(false);
  const save = useAction();

  const submit = async () => {
    setSaved(false);
    const r = await save.run(() =>
      keyedAnswer(
        actions.save,
        "ReferralSettingsScreen.save",
      )({
        isOn,
        referrerPoints: points,
        newCustomerReward: reward,
        newCustomerPoints: reward === "points" ? newPoints : "",
        newCustomerVoucherId: reward === "voucher" ? voucherId : null,
        promoterPay: pay,
      }),
    );
    if (r) setSaved(true);
  };

  return (
    <div className="app-stack ref-screen">
      <PageHeader
        title={t("referrals.settings.title")}
        meta={<span className="ref-muted">{t("referrals.settings.subtitle")}</span>}
        breadcrumbs={[t("settings.nav.group")]}
      />
      <Card
        title={t("referrals.settings.rewardsTitle")}
        subtitle={canEdit ? undefined : t("referrals.settings.ownerOnly")}
      >
        <div className="ref-stack">
          <Toggle
            checked={isOn}
            onChange={setIsOn}
            disabled={!canEdit}
            label={t("referrals.settings.isOn")}
            hint={t("referrals.settings.isOnHint")}
          />
          {!isLoyaltyOn ? (
            <p className="ref-muted ref-small">{t("referrals.settings.loyaltyOff")}</p>
          ) : null}
          <div className="ref-grid">
            <Field
              label={t("referrals.settings.referrerPoints")}
              hint={t("referrals.settings.referrerPointsHint")}
            >
              <Input
                inputMode="decimal"
                value={points}
                disabled={!canEdit}
                onChange={(e) => setPoints(e.target.value)}
              />
            </Field>
            <Field
              label={t("referrals.settings.promoterPay", { currency })}
              hint={t("referrals.settings.promoterPayHint")}
            >
              <Input
                inputMode="decimal"
                value={pay}
                disabled={!canEdit}
                onChange={(e) => setPay(e.target.value)}
              />
            </Field>
          </div>
          <Segmented<NewCustomerReward>
            label={t("referrals.settings.newReward")}
            value={reward}
            disabled={!canEdit}
            onChange={setReward}
            options={[
              { value: "none", label: t("referrals.settings.reward.none") },
              { value: "points", label: t("referrals.settings.reward.points") },
              { value: "voucher", label: t("referrals.settings.reward.voucher") },
            ]}
          />
          {reward === "voucher" ? (
            vouchers.length ? (
              <Field
                label={t("referrals.settings.voucher")}
                hint={t("referrals.settings.voucherHint")}
              >
                <Select
                  value={voucherId}
                  disabled={!canEdit}
                  onChange={(e) => setVoucherId(e.target.value)}
                  options={[
                    { value: "", label: t("referrals.settings.voucherPick") },
                    ...vouchers.map((v) => ({ value: v.id, label: v.name })),
                  ]}
                />
              </Field>
            ) : (
              <p className="ref-muted ref-small">{t("referrals.settings.noVouchers")}</p>
            )
          ) : null}
          {reward === "points" ? (
            <Field label={t("referrals.settings.newPoints")}>
              <Input
                inputMode="decimal"
                value={newPoints}
                disabled={!canEdit}
                onChange={(e) => setNewPoints(e.target.value)}
              />
            </Field>
          ) : null}
          <p className="ref-muted ref-small">{t("referrals.settings.noDoublePay")}</p>
          <ReferralErrors errors={save.errors} />
          {canEdit ? (
            <div className="ref-actions">
              <ActionButton
                variant="primary"
                disabled={save.busy}
                onAction={() => submit()}
                done={saved}
              >
                {t("referrals.settings.save")}
              </ActionButton>
            </div>
          ) : null}
        </div>
      </Card>
      {promoters ? (
        <PromotersCard
          page={promoters}
          canEdit={canEdit}
          save={actions.savePromoter}
          countryCode={countryCode}
        />
      ) : null}
    </div>
  );
}

function PromotersCard({
  page,
  canEdit,
  save,
  countryCode,
}: {
  countryCode: string;
  page: PromotersPage;
  canEdit: boolean;
  save: ReferralSettingsActions["savePromoter"];
}) {
  const [name, setName] = useState("");
  const [mobile, setMobile] = useState("");
  const [staffId, setStaffId] = useState("");
  const add = useAction();
  const change = useAction();

  const addOutside = async () => {
    const r = await add.run(() => keyedAnswer(save, "PromotersCard.save")({ name, mobile }));
    if (r) {
      setName("");
      setMobile("");
    }
  };
  const addStaff = async () => {
    if (!staffId) return;
    const r = await add.run(() => keyedAnswer(save, "PromotersCard.save")({ staffId }));
    if (r) setStaffId("");
  };
  const setActive = (p: Promoter, on: boolean) =>
    change.run(() =>
      keyedAnswer(
        save,
        "PromotersCard.save",
      )(
        p.is_staff
          ? { id: p.id, staffId: p.staff_id, isActive: on }
          : { id: p.id, name: p.name, mobile: p.mobile, isActive: on },
      ),
    );

  return (
    <Card title={t("referrals.promoters.title")} subtitle={t("referrals.promoters.subtitle")}>
      <div className="ref-stack">
        {page.promoters.length ? (
          <ul className="ref-list">
            {page.promoters.map((p) => (
              <li key={p.id} className="ref-row">
                <div className="ref-row__main">
                  <span className="ref-row__name">{p.name}</span>
                  <span className="ref-muted ref-small">
                    {" · "}
                    {p.is_staff ? t("referrals.promoters.staff") : t("referrals.promoters.outside")}
                    {" · "}
                    <span className="ref-figure">{displayPhone(p.mobile)}</span>
                    {" · "}
                    {t("referrals.promoters.count", { n: String(p.referrals) })}
                  </span>
                </div>
                <Toggle
                  checked={p.is_active}
                  disabled={!canEdit || change.busy}
                  onChange={(on) => void setActive(p, on)}
                  ariaLabel={t("referrals.promoters.activeFor", { name: p.name })}
                  stateWords={[t("referrals.promoters.active"), t("referrals.promoters.inactive")]}
                />
              </li>
            ))}
          </ul>
        ) : (
          <p className="ref-muted">{t("referrals.promoters.none")}</p>
        )}
        <ReferralErrors errors={change.errors} />
        {canEdit ? (
          <>
            <div className="ref-grid">
              <Field label={t("referrals.promoters.name")}>
                <Input value={name} maxLength={120} onChange={(e) => setName(e.target.value)} />
              </Field>
              <Field label={t("referrals.promoters.mobile")}>
                <PhoneInput value={mobile} defaultCode={countryCode} onChange={setMobile} />
              </Field>
            </div>
            <div className="ref-actions">
              <ActionButton
                variant="secondary"
                disabled={add.busy}
                onAction={() => addOutside()}
                doneLabel={false}
              >
                {t("referrals.promoters.addOutside")}
              </ActionButton>
            </div>
            {page.staff.length ? (
              <div className="ref-pick">
                <Field label={t("referrals.promoters.staffPick")}>
                  <Select
                    value={staffId}
                    onChange={(e) => setStaffId(e.target.value)}
                    options={[
                      { value: "", label: t("referrals.promoters.staffChoose") },
                      ...page.staff.map((s) => ({ value: s.id, label: s.name })),
                    ]}
                  />
                </Field>
                <ActionButton
                  variant="secondary"
                  disabled={add.busy || !staffId}
                  onAction={() => addStaff()}
                  doneLabel={false}
                >
                  {t("referrals.promoters.addStaff")}
                </ActionButton>
              </div>
            ) : null}
            <ReferralErrors errors={add.errors} />
          </>
        ) : null}
      </div>
    </Card>
  );
}
