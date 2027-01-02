"use client";

import { Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { Segmented } from "@/modules/customers/components/Segmented";
import { type Person } from "../model";

/** "Who is it for": the number holder, one of the people listed under the number, or someone new. */
export const HOLDER = "holder";
export const NEW_PERSON = "new";

/** The step number in front of a panel title. Decoration only: the title stays the heading's name. */
export function Step({ n }: { n: number }) {
  return (
    <span className="jobs-step" aria-hidden="true">
      {n}
    </span>
  );
}

/** Whom under this number the order is for: its holder, someone already known, or someone new. */
export function WhoFor({
  holder,
  people,
  choice,
  onChoice,
  name,
  onName,
  relation,
  onRelation,
  nameMissing,
}: {
  holder: string;
  people: Person[];
  choice: string;
  onChoice: (choice: string) => void;
  name: string;
  onName: (name: string) => void;
  relation: string;
  onRelation: (relation: string) => void;
  nameMissing: boolean;
}) {
  return (
    <>
      <Field label={t("jobs.entry.whoFor")} hint={t("jobs.entry.whoForHint")}>
        <Segmented<string>
          label={t("jobs.entry.whoFor")}
          value={choice}
          onChange={onChoice}
          options={[
            { value: HOLDER, label: t("jobs.entry.holder", { name: holder }) },
            ...people.map((p) => ({
              value: p.id,
              label: p.relation ? `${p.name} · ${p.relation}` : p.name,
            })),
            { value: NEW_PERSON, label: t("jobs.entry.someoneElse") },
          ]}
        />
      </Field>
      {choice === NEW_PERSON ? (
        <div className="cust-form-grid">
          <Field
            label={t("jobs.entry.personName")}
            required
            error={nameMissing ? t("jobs.errors.name_required") : undefined}
          >
            <Input value={name} maxLength={120} onChange={(e) => onName(e.target.value)} />
          </Field>
          <Field label={t("jobs.entry.personRelation")} hint={t("jobs.entry.personRelationHint")}>
            <Input value={relation} maxLength={40} onChange={(e) => onRelation(e.target.value)} />
          </Field>
        </div>
      ) : null}
    </>
  );
}
