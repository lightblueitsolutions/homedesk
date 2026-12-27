"use client";
import { useMayChange } from "@/core/ui/may-change";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Button, Input, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  PACKAGE_KINDS,
  hasPrepaid,
  hasVisits,
  type MembershipErrorKey,
  type MembershipResult,
  type PackageKind,
  type PackageRow,
  type PackagesList,
} from "../model";
import { MembershipErrors } from "./Feedback";
import "./memberships.css";
import { useFormats } from "@/core/regional/RegionalProvider";

type Save = (input: unknown) => Promise<MembershipResult<{ id: string }>>;

function PackageForm({
  pkg,
  workspaces,
  save,
  onDone,
}: {
  pkg: PackageRow | null;
  workspaces: { id: string; name: string }[];
  save: WithKey<Save>;
  onDone: () => void;
}) {
  const [name, setName] = useState(pkg?.name ?? "");
  const [kind, setKind] = useState<PackageKind>(pkg?.kind ?? "visit_bundle");
  const [visits, setVisits] = useState(pkg?.visits ? String(pkg.visits) : "");
  const [ws, setWs] = useState<string[]>(pkg?.visit_workspace_ids ?? []);
  const [prepaid, setPrepaid] = useState(pkg?.prepaid_amount ? String(pkg.prepaid_amount) : "");
  const [price, setPrice] = useState(pkg ? String(pkg.price) : "");
  const [days, setDays] = useState(String(pkg?.valid_days ?? 365));
  const [active, setActive] = useState(pkg?.is_active ?? true);
  const [errors, setErrors] = useState<MembershipErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const submit = async () => {
    setBusy(true);
    const r = await keyedAnswer(
      save,
      "PackageForm.save",
    )({
      id: pkg?.id ?? null,
      name,
      kind,
      visits,
      workspaceIds: ws,
      prepaidAmount: prepaid,
      price,
      validDays: days,
      isActive: active,
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    onDone();
  };
  return (
    <form
      className="mbr-panel mbr-form"
      aria-label={pkg ? t("memberships.packages.edit") : t("memberships.packages.add")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <h3 className="mbr-title">
        {pkg ? t("memberships.packages.edit") : t("memberships.packages.add")}
      </h3>
      <Field label={t("memberships.packages.name")}>
        <Input maxLength={120} value={name} onChange={(e) => setName(e.target.value)} />
      </Field>
      <div className="mbr-form">
        <span className="mbr-muted">{t("memberships.packages.kind")}</span>
        <div className="mbr-seg" role="group" aria-label={t("memberships.packages.kind")}>
          {PACKAGE_KINDS.map((k) => (
            <Button
              key={k}
              size="sm"
              variant={kind === k ? "primary" : "secondary"}
              aria-pressed={kind === k}
              onClick={() => setKind(k)}
            >
              {t(`memberships.kinds.${k}`)}
            </Button>
          ))}
        </div>
      </div>
      {hasVisits(kind) ? (
        <fieldset className="mbr-form">
          <legend className="mbr-muted">{t("memberships.packages.workspaces")}</legend>
          <Field label={t("memberships.packages.visits")}>
            <Input inputMode="numeric" value={visits} onChange={(e) => setVisits(e.target.value)} />
          </Field>
          <ToggleList
            items={workspaces.map((w) => ({ id: w.id, label: w.name, checked: ws.includes(w.id) }))}
            onChange={(id, on) =>
              setWs((l) => (on ? [...new Set([...l, id])] : l.filter((x) => x !== id)))
            }
          />
        </fieldset>
      ) : null}
      <div className="mbr-form mbr-form--row">
        {hasPrepaid(kind) ? (
          <Field
            label={t("memberships.packages.prepaid")}
            hint={t("memberships.packages.prepaidHint")}
          >
            <Input
              inputMode="decimal"
              value={prepaid}
              onChange={(e) => setPrepaid(e.target.value)}
            />
          </Field>
        ) : null}
        <Field label={t("memberships.packages.price")}>
          <Input inputMode="decimal" value={price} onChange={(e) => setPrice(e.target.value)} />
        </Field>
        <Field label={t("memberships.packages.days")} hint={t("memberships.packages.daysHint")}>
          <Input inputMode="numeric" value={days} onChange={(e) => setDays(e.target.value)} />
        </Field>
      </div>
      <Toggle checked={active} onChange={setActive} label={t("memberships.packages.active")} />
      <p className="mbr-muted">{t("memberships.packages.soldStay")}</p>
      <div className="mbr-actions">
        <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
          {t("memberships.common.save")}
        </ActionButton>
        <Button variant="ghost" onClick={onDone}>
          {t("memberships.common.cancel")}
        </Button>
      </div>
      <MembershipErrors errors={errors} />
    </form>
  );
}

/** Settings, Membership packages (section 6.1): the list, and one form to add or change a package. */
export function PackagesScreen({
  data,
  currency,
  save,
}: {
  data: PackagesList;
  currency: string;
  save: WithKey<Save>;
}) {
  const formats = useFormats();
  // The list is also read by who sells packages: the page says who may change them.
  const mayChange = useMayChange() && data.may_manage;
  const router = useRouter();
  const [editing, setEditing] = useState<string | "new" | null>(null);
  const done = () => {
    setEditing(null);
    router.refresh();
  };
  const wsName = new Map(data.workspaces.map((w) => [w.id, w.name]));
  return (
    <div className="mbr-form">
      {editing === "new" ? (
        <PackageForm pkg={null} workspaces={data.workspaces} save={save} onDone={done} />
      ) : mayChange ? (
        <div className="mbr-actions">
          <Button variant="primary" onClick={() => setEditing("new")}>
            {t("memberships.packages.add")}
          </Button>
        </div>
      ) : null}
      {data.packages.length === 0 ? (
        <p className="mbr-muted">{t("memberships.packages.none")}</p>
      ) : (
        <ul className="mbr-list" aria-label={t("memberships.packages.title")}>
          {data.packages.map((p) =>
            editing === p.id ? (
              <li key={p.id}>
                <PackageForm pkg={p} workspaces={data.workspaces} save={save} onDone={done} />
              </li>
            ) : (
              <li key={p.id} className="mbr-item">
                <div className="mbr-row">
                  <strong>{p.name}</strong>
                  <Badge tone={p.is_active ? "brand" : "neutral"}>
                    {p.is_active ? t("memberships.common.on") : t("memberships.common.off")}
                  </Badge>
                </div>
                <p className="mbr-muted">
                  {[
                    p.visits !== null
                      ? t("memberships.common.visits", { n: String(p.visits) }) +
                        ` (${p.visit_workspace_ids.map((id) => wsName.get(id) ?? "").join(", ")})`
                      : null,
                    p.prepaid_amount !== null
                      ? t("memberships.common.balanceOf", {
                          amount: formats.money(p.prepaid_amount, currency),
                        })
                      : null,
                    t("memberships.common.priceDays", {
                      price: formats.money(p.price, currency),
                      days: String(p.valid_days),
                    }),
                    t("memberships.packages.sold", { n: String(p.sold) }),
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </p>
                {mayChange ? (
                  <div className="mbr-actions">
                    <Button variant="secondary" size="sm" onClick={() => setEditing(p.id)}>
                      {t("memberships.common.change")}
                    </Button>
                  </div>
                ) : null}
              </li>
            ),
          )}
        </ul>
      )}
    </div>
  );
}
