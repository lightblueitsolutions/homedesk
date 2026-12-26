"use client";

import { Select, useSoftNavigate } from "@/core/ui";
import { Field } from "@/modules/customers/components/Field";
import { hrefFor, type Asked, type Place } from "../model";

/** The location of a list, when there is more than one to choose from. */
export function PlaceSelect({
  path,
  asked,
  label,
  places,
  value,
}: {
  path: string;
  asked: Asked;
  label: string;
  places: Place[];
  value: string;
}) {
  const [pending, navigate] = useSoftNavigate();
  if (places.length < 2) return null;
  return (
    <div className="sc-place" aria-busy={pending || undefined}>
      <Field label={label}>
        <Select
          value={value}
          onChange={(e) => navigate(hrefFor(path, { ...asked, loc: e.target.value, page: 1 }))}
          options={places.map((p) => ({ value: p.id, label: p.name }))}
        />
      </Field>
    </div>
  );
}
