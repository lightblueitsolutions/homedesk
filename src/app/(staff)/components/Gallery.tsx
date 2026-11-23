"use client";

import { useState } from "react";
import { t } from "@/core/i18n";
import {
  Card,
  DataTable,
  PageHeader,
  RowToggle,
  SelectAllToggle,
  Toggle,
  ToggleList,
} from "@/core/ui";

interface Row {
  id: string;
  name: string;
  role: string;
}

const ROWS: Row[] = [
  { id: "r1", name: t("shell.components.rowOne"), role: t("shell.components.roleDesk") },
  { id: "r2", name: t("shell.components.rowTwo"), role: t("shell.components.roleField") },
  { id: "r3", name: t("shell.components.rowThree"), role: t("shell.components.roleDesk") },
];

export function ComponentsGallery() {
  const [single, setSingle] = useState(true);
  const [list, setList] = useState<Record<string, boolean>>({ a: true, b: false, c: false });
  const [picked, setPicked] = useState<Record<string, boolean>>({});

  const allOn = ROWS.every((r) => picked[r.id]);
  const items = [
    { id: "a", label: t("shell.components.listAlpha") },
    { id: "b", label: t("shell.components.listBeta") },
    { id: "c", label: t("shell.components.listGamma") },
  ].map((i) => ({ ...i, checked: Boolean(list[i.id]) }));

  return (
    <div className="app-stack">
      <PageHeader title={t("shell.components.title")} />
      <Card title={t("shell.components.togglesTitle")}>
        <Toggle
          label={t("shell.components.toggleLabel")}
          hint={t("shell.components.toggleHint")}
          checked={single}
          onChange={setSingle}
        />
        <Toggle
          label={t("shell.components.disabledLabel")}
          hint={t("shell.components.disabledHint")}
          checked
          disabled
          onChange={() => {}}
        />
      </Card>
      <Card title={t("shell.components.listTitle")}>
        <ToggleList
          items={items}
          onChange={(id, next) => setList((p) => ({ ...p, [id]: next }))}
          onSetAll={(next) => setList({ a: next, b: next, c: next })}
        />
      </Card>
      <Card title={t("shell.components.tableTitle")} flush>
        <DataTable<Row>
          columns={[
            {
              key: "pick",
              header: (
                <SelectAllToggle
                  checked={allOn}
                  onChange={(next) => setPicked(Object.fromEntries(ROWS.map((r) => [r.id, next])))}
                />
              ) as unknown as string,
              width: "64px",
              render: (r) => (
                <RowToggle
                  rowLabel={r.name}
                  checked={Boolean(picked[r.id])}
                  onChange={(next) => setPicked((p) => ({ ...p, [r.id]: next }))}
                />
              ),
            },
            { key: "name", header: t("shell.components.colName") },
            { key: "role", header: t("shell.components.colRole") },
          ]}
          rows={ROWS.map((r) => ({ ...r, selected: Boolean(picked[r.id]) }))}
          empty={t("core.table.empty")}
        />
      </Card>
    </div>
  );
}
