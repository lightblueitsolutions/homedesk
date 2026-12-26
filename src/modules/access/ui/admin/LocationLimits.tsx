"use client";

import { ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import type { ExcludableArea } from "@/core/permissions/catalogue";

export interface Exclusion {
  branchId: string;
  area: ExcludableArea;
}

/**
 * Standard 6.4: under each of the person's locations, the areas of their role as switches, all on
 * by default. Switching one off removes that area at that location only. It can only remove: the
 * role decides what exists, this panel never adds anything.
 */
export function LocationLimits({
  branches,
  ordersOnly = [],
  areas,
  value,
  onChange,
}: {
  /** The locations switched on for the person, in the form's order. */
  branches: Array<{ id: string; name: string }>;
  /** Locations that are not theirs, whose orders they handle as part of one front desk (DL-5923). */
  ordersOnly?: Array<{ id: string; name: string }>;
  /** The role's areas that a location can switch off. */
  areas: ExcludableArea[];
  /** The areas switched OFF. */
  value: Exclusion[];
  onChange: (next: Exclusion[]) => void;
}) {
  const off = (branchId: string, area: ExcludableArea) =>
    value.some((e) => e.branchId === branchId && e.area === area);
  const set = (branchId: string, area: ExcludableArea, on: boolean) => {
    const rest = value.filter((e) => !(e.branchId === branchId && e.area === area));
    onChange(on ? rest : [...rest, { branchId, area }]);
  };
  const setBranch = (branchId: string, on: boolean) => {
    const rest = value.filter((e) => e.branchId !== branchId);
    onChange(on ? rest : [...rest, ...areas.map((area) => ({ branchId, area }))]);
  };

  return (
    <section className="adm-panel" aria-labelledby="adm-location-limits">
      <h2 className="adm-panel__title" id="adm-location-limits">
        {t("access.admin.staff.locationLimits.title")}
      </h2>
      <p className="adm-muted">{t("access.admin.staff.locationLimits.hint")}</p>
      <div className="adm-location-limits">
        {branches.map((b) => {
          const offCount = areas.filter((a) => off(b.id, a)).length;
          return (
            <div key={b.id} className="adm-location-limits__branch">
              <h3 className="adm-location-limits__name">
                {b.name}
                <span className="adm-muted">
                  {offCount
                    ? t("access.admin.staff.locationLimits.someOff", { count: offCount })
                    : t("access.admin.staff.locationLimits.allOn")}
                </span>
              </h3>
              <ToggleList
                showBulk={areas.length > 3}
                items={areas.map((area) => ({
                  id: area,
                  label: t(`access.admin.staff.locationLimits.areas.${area}`),
                  checked: !off(b.id, area),
                }))}
                onChange={(area, next) => set(b.id, area as ExcludableArea, next)}
                onSetAll={(next) => setBranch(b.id, next)}
              />
            </div>
          );
        })}
      </div>
      {ordersOnly.length > 0 ? (
        <>
          <h3 className="adm-location-limits__name">
            {t("access.admin.staff.locationLimits.othersTitle")}
          </h3>
          <p className="adm-muted">{t("access.admin.staff.locationLimits.othersHint")}</p>
          <ToggleList
            showBulk={ordersOnly.length > 3}
            items={ordersOnly.map((b) => ({
              id: b.id,
              label: b.name,
              checked: !off(b.id, "jobs"),
            }))}
            onChange={(id, next) => set(id, "jobs", next)}
            onSetAll={(next) => {
              const ids = ordersOnly.map((b) => b.id);
              const rest = value.filter((e) => !(ids.includes(e.branchId) && e.area === "jobs"));
              onChange(
                next
                  ? rest
                  : [...rest, ...ids.map((branchId) => ({ branchId, area: "jobs" as const }))],
              );
            }}
          />
        </>
      ) : null}
    </section>
  );
}
