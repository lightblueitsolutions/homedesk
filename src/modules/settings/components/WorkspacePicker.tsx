"use client";

import { t } from "@/core/i18n";
import { Field, Select } from "@/core/ui";
import type { Workspace } from "../types";

/** The workspace a per-workspace settings list belongs to. */
export function WorkspacePicker({
  workspaces,
  value,
  onChange,
}: {
  workspaces: Workspace[];
  value: string;
  onChange: (id: string) => void;
}) {
  return (
    <div className="settings-picker">
      <Field id="wp-1" label={t("settings.common.workspace")}>
        <Select
          id="wp-1"
          value={value}
          onChange={(e) => onChange(e.target.value)}
          options={workspaces.map((w) => ({ value: w.id, label: w.display_name }))}
        />
      </Field>
    </div>
  );
}
