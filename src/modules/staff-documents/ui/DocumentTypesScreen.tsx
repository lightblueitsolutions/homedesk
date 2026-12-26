"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { DocumentType, StaffDocErrorKey, StaffDocResult } from "../model";
import { DocErrors } from "./StaffDocuments";
import "./staff-documents.css";

type Save = (input: unknown) => Promise<StaffDocResult>;

function TypeRow({ type, save }: { type: DocumentType; save: WithKey<Save> }) {
  const router = useRouter();
  const [label, setLabel] = useState(type.label);
  const [errors, setErrors] = useState<StaffDocErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const send = async (next: { label: string; isActive: boolean }) => {
    setBusy(true);
    const r = await keyedAnswer(
      save,
      "TypeRow.save",
    )({ id: type.id, sortOrder: type.sort_order, ...next });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    router.refresh();
  };
  return (
    <li className="sdoc-row">
      <div className="sdoc-type">
        <Field label={t("staffDocuments.types.name")}>
          <Input value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} />
        </Field>
        <div className="sdoc-type__actions">
          <ActionButton
            doneLabel={false}
            variant="secondary"
            disabled={busy || label.trim() === type.label || !label.trim()}
            onAction={() => send({ label, isActive: type.is_active })}
          >
            {t("staffDocuments.actions.save")}
          </ActionButton>
          <Toggle
            label={t("staffDocuments.types.inUse")}
            checked={type.is_active}
            disabled={busy}
            onChange={(on) => void send({ label: type.label, isActive: on })}
          />
        </div>
      </div>
      <DocErrors errors={errors} />
    </li>
  );
}

/** The company's list of staff document types: rename, switch off (kept for old documents), add. */
export function DocumentTypesScreen({
  types,
  save,
}: {
  types: DocumentType[];
  save: WithKey<Save>;
}) {
  const router = useRouter();
  const [label, setLabel] = useState("");
  const [errors, setErrors] = useState<StaffDocErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const add = async () => {
    setBusy(true);
    const next = types.reduce((m, x) => Math.max(m, x.sort_order), 0) + 1;
    const r = await keyedAnswer(
      save,
      "DocumentTypesScreen.save",
    )({ label, isActive: true, sortOrder: Math.min(next, 999) });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setLabel("");
    router.refresh();
  };
  return (
    <div className="app-stack">
      <section className="sdoc-panel">
        <p className="sdoc-muted">{t("staffDocuments.types.hint")}</p>
        <ul className="sdoc-list">
          {types.map((x) => (
            <TypeRow key={`${x.id}-${x.label}-${x.is_active}`} type={x} save={save} />
          ))}
        </ul>
      </section>
      <section className="sdoc-panel">
        <h2 className="sdoc-panel__title">{t("staffDocuments.types.addTitle")}</h2>
        <form
          className="sdoc-form"
          onSubmit={(e) => {
            e.preventDefault();
            void add();
          }}
        >
          <Field label={t("staffDocuments.types.name")} required>
            <Input value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} />
          </Field>
          <DocErrors errors={errors} />
          <div className="sdoc-form__actions">
            <ActionButton
              busy={busy}
              doneLabel={false}
              type="submit"
              variant="primary"
              disabled={!label.trim()}
            >
              {t("staffDocuments.types.add")}
            </ActionButton>
          </div>
        </form>
      </section>
    </div>
  );
}
