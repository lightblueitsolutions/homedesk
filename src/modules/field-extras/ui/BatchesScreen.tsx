"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Button, PageHeader, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import { postField } from "@/modules/field/components/client";
import type { DispatchOptions } from "@/modules/field/model";
import { BATCH_RADIUS_KM, type Batch } from "../model";
import "./field-extras.css";

export interface BatchWithOptions {
  batch: Batch;
  /** The dispatch choices of the batch's first job (people, transport, vehicles). Null: none. */
  options: DispatchOptions | null;
}

function BatchCard({ index, entry }: { index: number; entry: BatchWithOptions }) {
  const router = useRouter();
  const formats = useFormats();
  const { batch, options } = entry;
  const [included, setIncluded] = useState<string[]>(batch.jobs.map((j) => j.id));
  const [assigned, setAssigned] = useState("");
  const [transport, setTransport] = useState(options?.transport[0]?.id ?? "");
  const [vehicle, setVehicle] = useState("");
  const [driver, setDriver] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  const tOpt = options?.transport.find((x) => x.id === transport);
  const isExternal = Boolean(tOpt?.is_external);
  const needsDriver = Boolean(tOpt?.needs_driver);
  const chosen = batch.jobs.filter((j) => included.includes(j.id));

  const dispatch = async () => {
    if (!options) return;
    setMessage(null);
    setProblem(null);
    if (!isExternal && !assigned) return setProblem(t("fieldExtras.batches.pickPerson"));
    if (needsDriver && (!vehicle || !driver))
      return setProblem(t("fieldExtras.batches.pickVehicle"));
    setBusy(true);
    const refused: string[] = [];
    let done = 0;
    for (const [i, job] of chosen.entries()) {
      const r = await postField("dispatch", {
        jobId: job.id,
        move: true,
        // One van carries the whole batch: the second job onwards says so (the van is already out).
        clashReason: needsDriver && vehicle && i > 0 ? t("fieldExtras.batches.clashReason") : null,
        dispatch: {
          assignedStaffId: isExternal ? null : assigned,
          accompanyingStaffIds: [],
          leadWorkerId: null,
          transportOptionId: transport || null,
          vehicleId: needsDriver ? vehicle : null,
          driverStaffId: needsDriver ? driver : null,
          externalDriverId: null,
        },
      });
      if (r.ok) done += 1;
      else
        refused.push(
          r.heldUpBy
            ? t("fieldExtras.batches.heldUp", {
                number: job.jobNumber,
                other: r.heldUpBy.number,
                why: t(`field.errors.${r.error}`),
              })
            : t("fieldExtras.batches.refused", {
                number: job.jobNumber,
                why: t(`field.errors.${r.error}`),
              }),
        );
    }
    setBusy(false);
    setMessage(
      refused.length
        ? t("fieldExtras.batches.partial", { done, n: chosen.length, list: refused.join("; ") })
        : t("fieldExtras.batches.done", { n: done }),
    );
    router.refresh();
  };

  const titleId = `fx-batch-${index}`;
  return (
    <section className="fx-panel fx-batch" aria-labelledby={titleId} data-testid="route-batch">
      <div className="fx-item__head">
        <h2 id={titleId} className="fx-title">
          {t("fieldExtras.batches.batch", { n: index + 1 })}
        </h2>
        <span className="fx-muted">
          {batch.jobs.length === 1
            ? t("fieldExtras.batches.oneJob")
            : t("fieldExtras.batches.jobs", { n: batch.jobs.length })}
        </span>
      </div>
      {batch.laterDay ? (
        <p className="fx-batch__day">
          {t("fieldExtras.batches.later", { day: formats.weekday(batch.laterDay) })}
        </p>
      ) : null}
      {batch.pinCodes.length ? (
        <p className="fx-muted">
          {t("fieldExtras.batches.pins", { list: batch.pinCodes.join(", ") })}
        </p>
      ) : null}
      {batch.spreadKm !== null ? (
        <p className="fx-muted">{t("fieldExtras.batches.spread", { km: batch.spreadKm })}</p>
      ) : null}
      {batch.isUnlocated ? <p className="fx-muted">{t("fieldExtras.batches.unlocated")}</p> : null}

      <ul className="fx-batch__jobs">
        {batch.jobs.map((j) => (
          <li key={j.id} className="fx-batch__job">
            <div className="fx-batch__text">
              <Link
                href={`/jobs/${j.id}`}
                aria-label={t("fieldExtras.batches.open", { number: j.jobNumber })}
              >
                {j.jobNumber}
              </Link>
              <span className="fx-muted"> · {j.workspaceName}</span>
              {j.address ? <p className="fx-muted">{j.address}</p> : null}
              {j.requestedWindow ? (
                <p className="fx-muted">
                  {t("fieldExtras.batches.window", { window: j.requestedWindow })}
                </p>
              ) : null}
            </div>
            <Toggle
              checked={included.includes(j.id)}
              onChange={(on) =>
                setIncluded((cur) => (on ? [...cur, j.id] : cur.filter((x) => x !== j.id)))
              }
              ariaLabel={t("fieldExtras.batches.inBatchLabel", { number: j.jobNumber })}
              stateWords={[t("fieldExtras.batches.inBatch"), t("core.toggle.off")]}
            />
          </li>
        ))}
      </ul>

      {options ? (
        <>
          <div className="fx-row">
            {!isExternal ? (
              <div className="fx-grow">
                <Field label={t("fieldExtras.batches.assigned")}>
                  <Select
                    value={assigned}
                    onChange={(e) => setAssigned(e.target.value)}
                    options={[
                      { value: "", label: t("fieldExtras.batches.choose") },
                      ...options.staff.map((s) => ({ value: s.id, label: s.name })),
                    ]}
                  />
                </Field>
              </div>
            ) : null}
            <div className="fx-grow">
              <Field label={t("fieldExtras.batches.transport")}>
                <Select
                  value={transport}
                  onChange={(e) => setTransport(e.target.value)}
                  options={options.transport.map((x) => ({ value: x.id, label: x.name }))}
                />
              </Field>
            </div>
          </div>
          {needsDriver ? (
            <div className="fx-row">
              <div className="fx-grow">
                <Field label={t("fieldExtras.batches.vehicle")}>
                  <Select
                    value={vehicle}
                    onChange={(e) => setVehicle(e.target.value)}
                    options={[
                      { value: "", label: t("fieldExtras.batches.choose") },
                      ...options.vehicles.map((v) => ({
                        value: v.id,
                        label: `${v.name} · ${v.vehicle_number}`,
                      })),
                    ]}
                  />
                </Field>
              </div>
              <div className="fx-grow">
                <Field label={t("fieldExtras.batches.driver")}>
                  <Select
                    value={driver}
                    onChange={(e) => setDriver(e.target.value)}
                    options={[
                      { value: "", label: t("fieldExtras.batches.choose") },
                      ...options.drivers.map((d) => ({ value: d.id, label: d.name })),
                    ]}
                  />
                </Field>
              </div>
            </div>
          ) : null}
          {needsDriver && chosen.length > 1 ? (
            <p className="fx-muted" data-testid="batch-one-vehicle">
              {t("fieldExtras.batches.oneVehicle", { n: chosen.length })}
            </p>
          ) : null}
          <Button
            variant="primary"
            disabled={busy || !chosen.length || isExternal}
            onClick={() => void dispatch()}
          >
            {busy
              ? t("fieldExtras.batches.dispatching")
              : chosen.length === 1
                ? t("fieldExtras.batches.dispatchOne")
                : t("fieldExtras.batches.dispatch", { n: chosen.length })}
          </Button>
        </>
      ) : (
        <p className="fx-muted">{t("fieldExtras.batches.notAllowed")}</p>
      )}
      {problem ? (
        <p className="fx-needed" role="alert">
          {problem}
        </p>
      ) : null}
      {message ? (
        <p className="fx-ok" role="status">
          {message}
        </p>
      ) : null}
    </section>
  );
}

/**
 * Route batching (Phase 3 section 12): "Suggest batches" groups a branch's Ready jobs by pin code
 * and straight-line distance for one driver. Staff accept or change a batch (toggle jobs out), then
 * dispatch it; the driver still chooses the order. Suggestions only: nothing moves until Dispatch.
 */
export function BatchesScreen({
  branches,
  branchId,
  entries,
  more = 0,
}: {
  branches: Array<{ id: string; name: string }>;
  branchId: string;
  entries: BatchWithOptions[];
  /** Batches that wait behind those on the page. */
  more?: number;
}) {
  const router = useRouter();
  return (
    <div className="app-stack">
      <PageHeader title={t("fieldExtras.batches.title")} />
      <p className="fx-muted">{t("fieldExtras.batches.hint", { km: BATCH_RADIUS_KM })}</p>
      <div className="fx-row">
        {branches.length > 1 ? (
          <div className="fx-grow">
            <Field label={t("fieldExtras.batches.branch")}>
              <Select
                value={branchId}
                onChange={(e) => router.push(`/jobs/batches?branch=${e.target.value}`)}
                options={branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          </div>
        ) : null}
        <Button variant="secondary" onClick={() => router.refresh()}>
          {t("fieldExtras.batches.refresh")}
        </Button>
      </div>
      {entries.length ? (
        entries.map((e, i) => (
          <BatchCard key={e.batch.jobs.map((j) => j.id).join("-")} index={i} entry={e} />
        ))
      ) : (
        <p className="fx-muted">{t("fieldExtras.batches.none")}</p>
      )}
      {more > 0 ? <p className="fx-muted">{t("fieldExtras.batches.more", { n: more })}</p> : null}
    </div>
  );
}
