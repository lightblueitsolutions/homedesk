"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Badge, Button, Dialog, Input, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { Field } from "@/modules/customers/components/Field";
import type { CustomerOffers, Entitlement, OffersResult } from "../model";
import { OffersErrors, newKey, useOffersAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";
import { localToIso } from "@/modules/vouchers/model";

export interface FreeDeliveryActions {
  add: (input: {
    customerId: string;
    workspaceIds: string[];
    endsAt: string | null;
    reason: string;
    requestKey: string;
  }) => Promise<OffersResult>;
  remove: WithKey<(input: { entitlementId: string; reason: string }) => Promise<OffersResult>>;
}

function AddDialog({
  customerId,
  data,
  onClose,
  add,
}: {
  customerId: string;
  data: CustomerOffers;
  onClose: () => void;
  add: FreeDeliveryActions["add"];
}) {
  const formats = useFormats();
  const router = useRouter();
  const [key] = useState(newKey);
  const [chosen, setChosen] = useState<Set<string>>(new Set());
  const [noEnd, setNoEnd] = useState(true);
  const [endsOn, setEndsOn] = useState("");
  // The end of the day, until another time is typed.
  const [endsTime, setEndsTime] = useState("23:59");
  const [reason, setReason] = useState("");
  const { busy, errors, setErrors, run, held } = useOffersAction();

  const submit = async () => {
    let endsAt: string | null = null;
    if (!noEnd) {
      // The chosen day and time where the company is, wherever this browser is.
      endsAt = localToIso(`${endsOn}T${endsTime}`, formats.settings.timeZone);
      // Never saved without it: an offer with no end is a different promise.
      if (!endsAt) {
        setErrors(["ends_invalid"]);
        return;
      }
    }
    const ok = await run(() =>
      add({ customerId, workspaceIds: [...chosen], endsAt, reason, requestKey: key }),
    );
    if (ok) {
      onClose();
      router.refresh();
    }
  };

  return (
    <Dialog
      open
      title={t("deliveryOffers.customer.add")}
      description={t("deliveryOffers.customer.addHelp")}
      onClose={onClose}
      footer={
        <div className="dof-buttons">
          <Button variant="secondary" onClick={onClose}>
            {t("deliveryOffers.customer.cancel")}
          </Button>
          <Button variant="primary" disabled={busy} onClick={() => void submit()}>
            {t("deliveryOffers.customer.save")}
          </Button>
        </div>
      }
    >
      <form
        id="dof-add-form"
        className="dof-form"
        onSubmit={(e) => {
          e.preventDefault();
          void submit();
        }}
      >
        <OffersErrors errors={errors} />
        <HeldFields held={held}>
          <div className="dof-group">
            <span className="dof-label">{t("deliveryOffers.customer.workspaces")}</span>
            <ToggleList
              items={data.workspaces.map((w) => ({
                id: w.id,
                label: w.name,
                checked: chosen.has(w.id),
              }))}
              onChange={(id, on) =>
                setChosen((s) => {
                  const n = new Set(s);
                  if (on) n.add(id);
                  else n.delete(id);
                  return n;
                })
              }
            />
          </div>
          <Toggle checked={noEnd} onChange={setNoEnd} label={t("deliveryOffers.customer.noEnd")} />
          {noEnd ? null : (
            <div className="dof-grid">
              <Field label={t("deliveryOffers.customer.endsOn")} required>
                <Input type="date" value={endsOn} onChange={(e) => setEndsOn(e.target.value)} />
              </Field>
              <Field label={t("deliveryOffers.customer.endsTime")} required>
                <Input type="time" value={endsTime} onChange={(e) => setEndsTime(e.target.value)} />
              </Field>
            </div>
          )}
          <Field label={t("deliveryOffers.customer.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}

function RemoveDialog({
  item,
  onClose,
  remove,
}: {
  item: Entitlement;
  onClose: () => void;
  remove: FreeDeliveryActions["remove"];
}) {
  const router = useRouter();
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useOffersAction();
  return (
    <Dialog
      open
      title={t("deliveryOffers.customer.removeTitle")}
      onClose={onClose}
      footer={
        <div className="dof-buttons">
          <Button variant="secondary" onClick={onClose}>
            {t("deliveryOffers.customer.cancel")}
          </Button>
          <Button
            variant="primary"
            disabled={busy}
            onClick={() =>
              void run(() =>
                keyedAnswer(remove, "RemoveDialog.remove")({ entitlementId: item.id, reason }),
              ).then((ok) => {
                if (ok) {
                  onClose();
                  router.refresh();
                }
              })
            }
          >
            {t("deliveryOffers.customer.remove")}
          </Button>
        </div>
      }
    >
      <OffersErrors errors={errors} />
      <Field label={t("deliveryOffers.customer.removeReason")} required>
        <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
      </Field>
    </Dialog>
  );
}

/** Customer 360's free delivery (Phase 3 section 8.1): what is active, what ended, and who did it. */
export function FreeDeliveryCard({
  customerId,
  data,
  actions,
}: {
  customerId: string;
  data: CustomerOffers;
  actions: FreeDeliveryActions;
}) {
  const formats = useFormats();
  const [adding, setAdding] = useState(false);
  const [removing, setRemoving] = useState<Entitlement | null>(null);
  return (
    <section className="dof-card" aria-labelledby="dof-fd-title">
      <div className="dof-item__top">
        <h2 className="dof-card__title" id="dof-fd-title">
          {t("deliveryOffers.customer.title")}
        </h2>
        {data.can_manage ? (
          <Button size="sm" variant="secondary" onClick={() => setAdding(true)}>
            {t("deliveryOffers.customer.add")}
          </Button>
        ) : null}
      </div>
      {data.entitlements.length === 0 ? (
        <p className="dof-muted">{t("deliveryOffers.customer.none")}</p>
      ) : (
        <ul className="dof-list">
          {data.entitlements.map((e) => (
            <li key={e.id} className="dof-item">
              <div className="dof-item__top">
                <strong>{e.workspace_names.join(", ")}</strong>
                <Badge tone={e.is_active ? "brand" : "neutral"}>
                  {e.is_active
                    ? t("deliveryOffers.customer.active")
                    : e.removed_at
                      ? t("deliveryOffers.customer.removed")
                      : t("deliveryOffers.customer.ended")}
                </Badge>
              </div>
              <p className="dof-muted">
                {e.ends_at
                  ? t("deliveryOffers.customer.until", { date: formats.dateTime(e.ends_at) })
                  : t("deliveryOffers.customer.forever")}
                {" · "}
                {e.reason}
              </p>
              <p className="dof-muted">
                {t("deliveryOffers.customer.addedBy", {
                  name: e.created_by_name ?? "",
                  date: formats.date(e.created_at),
                })}
              </p>
              {e.removed_at ? (
                <p className="dof-muted">
                  {t("deliveryOffers.customer.removedBy", {
                    name: e.removed_by_name ?? "",
                    reason: e.removed_reason ?? "",
                  })}
                </p>
              ) : null}
              {data.can_manage && e.is_active ? (
                <div className="dof-buttons">
                  <Button size="sm" variant="secondary" onClick={() => setRemoving(e)}>
                    {t("deliveryOffers.customer.remove")}
                  </Button>
                </div>
              ) : null}
            </li>
          ))}
        </ul>
      )}
      {adding ? (
        <AddDialog
          customerId={customerId}
          data={data}
          onClose={() => setAdding(false)}
          add={actions.add}
        />
      ) : null}
      {removing ? (
        <RemoveDialog item={removing} onClose={() => setRemoving(null)} remove={actions.remove} />
      ) : null}
    </section>
  );
}
