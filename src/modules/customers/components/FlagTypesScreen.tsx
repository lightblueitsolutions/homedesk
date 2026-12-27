"use client";

import { useCallback, useEffect, useState } from "react";
import { ActionButton, Badge, Card, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { useMayChange } from "@/core/ui/may-change";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { errorText } from "./format";
import type { FlagType, Tone } from "../types";

const TONES: Tone[] = ["warn", "danger", "info", "brand", "neutral"];

/**
 * The tenant's flag names (Owner, "Manage settings"). Flags are switched off, never deleted.
 * With recurring orders or leads on, a flag can also mean "do not contact".
 */
export function FlagTypesScreen({ contacts = false }: { contacts?: boolean }) {
  const { repo } = useCustomers();
  const mayChange = useMayChange();
  const t = useLabelled();
  const [rows, setRows] = useState<FlagType[]>([]);
  const [name, setName] = useState("");
  const [tone, setTone] = useState<Tone>("warn");
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(() => {
    repo
      .flagTypes()
      .then(setRows)
      .catch((e) => setError(errorText(e)));
  }, [repo]);
  useEffect(load, [load]);
  const save = async (input: Partial<FlagType> & { name: string }) => {
    setError(null);
    try {
      await repo.saveFlagType(input);
      load();
    } catch (e) {
      setError(errorText(e));
      throw e; // the button then shows no "Saved"
    }
  };
  return (
    <div className="cust-page">
      <PageHeader
        title={t("customers.flagTypes.title")}
        breadcrumbs={[t("customers.list.title")]}
      />
      {mayChange ? (
        <Card title={t("customers.flagTypes.addTitle")}>
          <div className="cust-inline-form">
            <Field label={t("customers.flagTypes.name")}>
              <Input value={name} maxLength={40} onChange={(e) => setName(e.target.value)} />
            </Field>
            <Field label={t("customers.flagTypes.tone")}>
              <Select
                value={tone}
                onChange={(e) => setTone(e.target.value as Tone)}
                options={TONES.map((x) => ({
                  value: x,
                  label: t(`customers.flagTypes.tones.${x}`),
                }))}
              />
            </Field>
            <ActionButton
              variant="primary"
              disabled={!name.trim()}
              onAction={() =>
                save({ name: name.trim(), tone, sort_order: rows.length + 1 }).then(() =>
                  setName(""),
                )
              }
            >
              {t("customers.flagTypes.add")}
            </ActionButton>
          </div>
        </Card>
      ) : null}
      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}
      <Card title={t("customers.flagTypes.listTitle")}>
        {contacts ? (
          <p className="cust-muted">{t("customers.flagTypes.stopsContactHint")}</p>
        ) : null}
        {rows.length === 0 ? <p className="cust-muted">{t("customers.flagTypes.none")}</p> : null}
        <ul className="cust-list">
          {rows.map((f) => (
            <li key={f.id} className="cust-list__item">
              <Badge tone={f.tone} dot={false}>
                {f.name}
              </Badge>
              <Toggle
                label={t("customers.flagTypes.inUse")}
                checked={f.is_active}
                disabled={!mayChange}
                onChange={(on) =>
                  save({ id: f.id, name: f.name, is_active: on }).catch(() => undefined)
                }
              />
              {contacts ? (
                <Toggle
                  label={t("customers.flagTypes.stopsContact")}
                  checked={f.stops_contact ?? false}
                  disabled={!mayChange}
                  onChange={(on) => save({ id: f.id, name: f.name, stops_contact: on })}
                />
              ) : null}
            </li>
          ))}
        </ul>
      </Card>
    </div>
  );
}
