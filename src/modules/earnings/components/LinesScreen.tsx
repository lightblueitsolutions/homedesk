"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useMemo, useState } from "react";
import {
  ActionButton,
  Button,
  Dialog,
  Input,
  PageHeader,
  RowToggle,
  Select,
  SelectAllToggle,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  actionable,
  LINE_STATUSES,
  type EarningsResult,
  type LineFilters,
  type LinesPage,
  type LineStatus,
} from "../model";
import { EarningsErrors, LineRow, TotalsGrid, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface LinesActions {
  load: (filters: {
    status: LineStatus | null;
    staffId: string | null;
    month: string | null;
    branchId: string | null;
  }) => Promise<LinesPage | null>;
  approve: WithKey<(lineIds: string[]) => Promise<EarningsResult<{ count: number }>>>;
  reject: WithKey<
    (input: { lineIds: string[]; reason: string }) => Promise<EarningsResult<{ count: number }>>
  >;
  settle: WithKey<
    (input: { lineIds: string[]; note: string }) => Promise<EarningsResult<{ count: number }>>
  >;
}

/**
 * Incentive lines (Phase 1 section 10.1): for the Owner, branch managers (their branches), approvers
 * and the people who mark incentives settled. Filters by person, status, month and branch; a toggle
 * at the start of each row selects it for Approve, Reject or Mark settled.
 */
export function LinesScreen({
  initial,
  initialFilters,
  currency,
  actions,
}: {
  initial: LinesPage | null;
  initialFilters: LineFilters;
  currency: string;
  actions: LinesActions;
}) {
  const formats = useFormats();
  const [page, setPage] = useState(initial);
  const [filters, setFilters] = useState<LineFilters>(initialFilters);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [dialog, setDialog] = useState<null | "reject" | "settle">(null);
  const [text, setText] = useState("");
  const [done, setDone] = useState<number | null>(null);
  const { busy, errors, setErrors, run } = useAction(false);

  const reload = async (next: LineFilters) => {
    setFilters(next);
    setSelected(new Set());
    setPage(await actions.load(next).catch(() => null));
  };

  const lines = useMemo(() => page?.lines ?? [], [page]);
  const decidable = actionable(lines, selected, "decide");
  const settleable = actionable(lines, selected, "settle");
  const selectable = lines.filter((l) => l.can_decide || l.can_settle);
  const allOn = selectable.length > 0 && selectable.every((l) => selected.has(l.id));

  const finish = async (count: number | undefined) => {
    setDialog(null);
    setText("");
    setDone(count ?? 0);
    await reload(filters);
  };

  if (!page) {
    return (
      <div className="app-stack earn-screen">
        <PageHeader title={t("earnings.lines.title")} breadcrumbs={[t("earnings.nav.group")]} />
        <p className="earn-muted">{t("earnings.lines.notAllowed")}</p>
      </div>
    );
  }

  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={t("earnings.lines.title")}
        meta={<span className="earn-muted">{t("earnings.lines.subtitle")}</span>}
        breadcrumbs={[t("earnings.nav.group")]}
      />

      <div className="earn-filters">
        <Field label={t("earnings.common.status")}>
          <Select
            value={filters.status ?? ""}
            onChange={(e) =>
              void reload({ ...filters, status: (e.target.value || null) as LineStatus | null })
            }
            options={[
              { value: "", label: t("earnings.common.all") },
              ...LINE_STATUSES.map((s) => ({ value: s, label: t(`earnings.status.${s}`) })),
            ]}
          />
        </Field>
        <Field label={t("earnings.common.person")}>
          <Select
            value={filters.staffId ?? ""}
            onChange={(e) => void reload({ ...filters, staffId: e.target.value || null })}
            options={[
              { value: "", label: t("earnings.common.all") },
              ...page.people.map((p) => ({ value: p.id, label: p.name })),
            ]}
          />
        </Field>
        <Field label={t("earnings.common.month")}>
          <Input
            type="month"
            value={filters.month ?? ""}
            onChange={(e) => void reload({ ...filters, month: e.target.value || null })}
          />
        </Field>
        {page.branches.length > 1 ? (
          <Field label={t("earnings.common.branch")}>
            <Select
              value={filters.branchId ?? ""}
              onChange={(e) => void reload({ ...filters, branchId: e.target.value || null })}
              options={[
                { value: "", label: t("earnings.common.all") },
                ...page.branches.map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
        ) : null}
      </div>

      <TotalsGrid totals={page.totals} currency={currency} />
      <EarningsErrors errors={errors} />
      {done !== null ? (
        <p className="earn-ok" role="status">
          {t("earnings.lines.done", { count: done })}
        </p>
      ) : null}
      {page.is_truncated ? <p className="earn-muted">{t("earnings.lines.truncated")}</p> : null}

      {lines.length ? (
        <>
          {selectable.length ? (
            <div className="earn-head-row">
              <SelectAllToggle
                checked={allOn}
                onChange={(on) => setSelected(new Set(on ? selectable.map((l) => l.id) : []))}
              />
              <span className="earn-muted">
                {t("earnings.lines.selected", { count: selected.size })}
              </span>
            </div>
          ) : null}
          <ul className="earn-list">
            {lines.map((l) => (
              <LineRow
                key={l.id}
                line={l}
                currency={currency}
                showPerson
                lead={
                  l.can_decide || l.can_settle ? (
                    <RowToggle
                      checked={selected.has(l.id)}
                      rowLabel={`${l.staff_name ?? ""} ${l.job_number}`}
                      onChange={(on) => {
                        const next = new Set(selected);
                        if (on) next.add(l.id);
                        else next.delete(l.id);
                        setSelected(next);
                        setDone(null);
                      }}
                    />
                  ) : undefined
                }
              />
            ))}
          </ul>
        </>
      ) : (
        <p className="earn-muted">{t("earnings.lines.empty")}</p>
      )}

      {selected.size ? (
        <div className="earn-bulk">
          <span className="earn-strong">
            {t("earnings.lines.selected", { count: selected.size })}
          </span>
          <div className="earn-actions">
            {page.can_approve ? (
              <>
                <ActionButton
                  busyLabel={t("core.feel.working")}
                  variant="primary"
                  disabled={busy || !decidable.length}
                  onAction={async () => {
                    const r = await run(() => keyed(actions.approve)(decidable.map((l) => l.id)));
                    if (r) await finish(r.count);
                  }}
                  doneLabel={false}
                >
                  {t("earnings.lines.approve")}
                </ActionButton>
                <Button
                  variant="danger"
                  disabled={busy || !decidable.length}
                  onClick={() => {
                    setErrors([]);
                    setDialog("reject");
                  }}
                >
                  {t("earnings.lines.reject")}
                </Button>
              </>
            ) : null}
            {page.can_settle ? (
              <Button
                variant="secondary"
                disabled={busy || !settleable.length}
                onClick={() => {
                  setErrors([]);
                  setDialog("settle");
                }}
              >
                {t("earnings.lines.settle")}
              </Button>
            ) : null}
          </div>
        </div>
      ) : null}

      <Dialog
        open={dialog === "reject"}
        title={t("earnings.lines.rejectTitle")}
        description={t("earnings.lines.rejectHint")}
        onClose={() => setDialog(null)}
        footer={
          <div className="earn-actions">
            <Button variant="ghost" onClick={() => setDialog(null)}>
              {t("earnings.common.cancel")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              variant="danger"
              disabled={busy || !text.trim()}
              onAction={async () => {
                const r = await run(() =>
                  keyed(actions.reject)({ lineIds: decidable.map((l) => l.id), reason: text }),
                );
                if (r) await finish(r.count);
              }}
              doneLabel={false}
            >
              {t("earnings.lines.reject")}
            </ActionButton>
          </div>
        }
      >
        <Field label={t("earnings.common.reason")} required>
          <Input value={text} maxLength={300} onChange={(e) => setText(e.target.value)} />
        </Field>
        <EarningsErrors errors={errors} />
      </Dialog>

      <Dialog
        open={dialog === "settle"}
        title={t("earnings.lines.settleTitle")}
        description={t("earnings.lines.settleHint")}
        onClose={() => setDialog(null)}
        footer={
          <div className="earn-actions">
            <Button variant="ghost" onClick={() => setDialog(null)}>
              {t("earnings.common.cancel")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              variant="primary"
              disabled={busy}
              onAction={async () => {
                const r = await run(() =>
                  keyed(actions.settle)({ lineIds: settleable.map((l) => l.id), note: text }),
                );
                if (r) await finish(r.count);
              }}
              doneLabel={false}
            >
              {t("earnings.lines.settle")}
            </ActionButton>
          </div>
        }
      >
        <p className="earn-strong">
          {t("earnings.lines.settleTotal", {
            amount: formats.money(
              settleable.reduce((sum, l) => sum + Number(l.amount), 0),
              currency,
            ),
          })}
        </p>
        <Field label={t("earnings.common.noteOptional")}>
          <Input value={text} maxLength={200} onChange={(e) => setText(e.target.value)} />
        </Field>
        <EarningsErrors errors={errors} />
      </Dialog>
    </div>
  );
}
