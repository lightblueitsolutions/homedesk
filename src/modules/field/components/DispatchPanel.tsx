"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import {
  ActionButton,
  Button,
  Card,
  Field,
  Input,
  Select,
  ToggleList,
  toast,
  useRefreshAndWait,
} from "@/core/ui";
import { trackingMessage, whatsappUrl, type DispatchOptions, type FieldErrorKey } from "../model";
import type { SmsOptionResult } from "@/modules/sms-options/model";
import { LinkSmsButton } from "@/modules/sms-options/ui/LinkSmsButton";
import { postField } from "./client";
import { LiveMap } from "./LiveMap";
import { laterWindow } from "@/core/ui/later";
import "@/core/phone/phone.css";
import type { PaymentPanelActions } from "@/modules/money/components/payment-actions";
import type { DriverLimitInfo } from "@/modules/money/model";
import { fillFirst } from "@/modules/jobs/components/CustomField";
import { fieldBoxId, type SheetField } from "@/modules/jobs/model";
import "@/modules/jobs/components/jobs.css";
import "./field.css";

const AddDriverDialog = laterWindow(() =>
  import("./AddDriverDialog").then((m) => m.AddDriverDialog),
);
const DriverLimitDialog = laterWindow(() =>
  import("@/modules/money/components/BillDialogs").then((m) => m.DriverLimitDialog),
);

/**
 * The dispatch panel (Phase 1 section 8.2) for one job: staff, accompanying staff, lead worker,
 * transport, vehicle and driver or external driver, the straight-line distance, the vehicle-clash
 * warning with its reason, the customer's tracking link and the live location map. The database
 * checks every rule again; this screen only helps choose.
 */
export function DispatchPanel({
  options,
  countMap,
  driverLimit,
  trackingSms,
  missing = [],
  customerPaysDelivery = false,
  countryCode = "+91",
}: {
  options: DispatchOptions;
  countMap: () => Promise<void>;
  /** Only for the Owner and the branch's managers: the money module's "allow above the cash limit" step. */
  driverLimit?: {
    info: DriverLimitInfo;
    currency: string;
    action: PaymentPanelActions["overrideDriverLimit"];
  } | null;
  /** "Send by SMS" beside "Send tracking link" (Phase 3 section 14), when the company has it on. */
  trackingSms?:
    | ((input: { jobId: string; requestKey: string }) => Promise<SmsOptionResult<{ sent: true }>>)
    | null;
  /** The order's own details that must be filled before it goes out, so a refusal can name them. */
  missing?: SheetField[];
  /** The code put in front of a new driver's mobile, such as "+91". */
  countryCode?: string;
  /** The customer pays a delivery fee: the extra charge line is then left out (DL-5906). */
  customerPaysDelivery?: boolean;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [, refreshAndWait] = useRefreshAndWait();
  const o = options;
  const assignedNow = o.team.find((m) => m.role === "assigned")?.staff_id ?? "";
  const [assigned, setAssigned] = useState(assignedNow);
  const [team, setTeam] = useState<string[]>(
    o.team.filter((m) => m.role === "accompanying").map((m) => m.staff_id),
  );
  const [lead, setLead] = useState(o.team.find((m) => m.is_lead_worker)?.staff_id ?? "");
  const [transport, setTransport] = useState(o.job.transport_option_id ?? o.transport[0]?.id ?? "");
  const [vehicle, setVehicle] = useState(o.job.vehicle_id ?? "");
  const [driver, setDriver] = useState(o.job.driver_staff_id ?? "");
  const [external, setExternal] = useState(o.job.external_driver_id ?? "");
  const [adding, setAdding] = useState(false);
  /** Drivers added here, until the page has read the list again. */
  const [added, setAdded] = useState<DispatchOptions["external_drivers"]>([]);
  const externals = [
    ...o.external_drivers,
    ...added.filter((a) => !o.external_drivers.some((d) => d.id === a.id)),
  ];
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<FieldErrorKey | null>(null);
  /** The other order of the trip that the refusal is about (DL-5910). */
  const [heldUpBy, setHeldUpBy] = useState<{ id: string; number: string } | null>(null);
  const [link, setLink] = useState<string | null>(null);
  const [allowOpen, setAllowOpen] = useState(false);

  const tOpt = o.transport.find((x) => x.id === transport);
  const isExternal = Boolean(tOpt?.is_external);
  const needsDriver = Boolean(tOpt?.needs_driver);
  const clash =
    needsDriver && vehicle ? (o.vehicles.find((v) => v.id === vehicle)?.out_on_job ?? null) : null;
  // The van needs a reason when it is newly chosen, or when this job goes out with it while the
  // van is out on another job (the database checks both, re-review B3).
  const isOut = o.job.stage_tag === "dispatched" || o.job.stage_tag === "in_progress";
  const clashIsNew = clash && (vehicle !== o.job.vehicle_id || !isOut);
  const teamChoices = useMemo(() => o.staff.filter((s) => s.id !== assigned), [o.staff, assigned]);
  const choose = { value: "", label: t("field.dispatch.choose") };
  // The assigned person leads until the desk chooses another of the team (P1B-016).
  const leadNow = lead && (lead === assigned || team.includes(lead)) ? lead : assigned;

  const save = async (move: boolean) => {
    setBusy(true);
    setError(null);
    setHeldUpBy(null);
    const r = await postField("dispatch", {
      jobId: o.job.id,
      move,
      clashReason: clashIsNew ? reason : null,
      dispatch: {
        assignedStaffId: isExternal ? null : assigned || null,
        accompanyingStaffIds: isExternal ? [] : team,
        leadWorkerId: o.workspace.is_lead_worker_used && !isExternal ? leadNow || null : null,
        transportOptionId: transport || null,
        vehicleId: needsDriver ? vehicle || null : null,
        driverStaffId: needsDriver ? driver || null : null,
        externalDriverId: isExternal ? external || null : null,
      },
    });
    if (!r.ok) {
      setBusy(false);
      setHeldUpBy(r.heldUpBy ?? null);
      return setError(r.error);
    }
    // Busy until the page shows the saved crew, then the result floats over it (section 25.4).
    await refreshAndWait();
    setBusy(false);
    toast.success(t("field.dispatch.saved"));
  };

  const sendLink = async () => {
    setBusy(true);
    setError(null);
    const r = await postField<{
      url: string;
      whatsappNumber: string | null;
      message: string | null;
    }>("tracking_link", {
      jobId: o.job.id,
    });
    setBusy(false);
    if (!r.ok) return setError(r.error);
    setLink(r.data.url);
    const wa = whatsappUrl(
      r.data.whatsappNumber,
      trackingMessage(r.data.message, r.data.url, `${t("field.tracking.title")}: {tracking link}`),
    );
    if (wa) window.open(wa, "_blank", "noopener,noreferrer");
    router.refresh();
  };

  const copy = async () => {
    if (!link) return;
    try {
      await navigator.clipboard.writeText(link);
      toast.success(t("field.dispatch.copied"));
    } catch {
      /* the link stays on screen to copy by hand */
    }
  };

  // A manager allows the driver here (same step as on the job sheet), then saves again.
  const allowDriver: PaymentPanelActions["overrideDriverLimit"] = async (input) => {
    const r = await driverLimit!.action(input);
    if (r.ok) {
      setError(null);
      toast.success(t("field.dispatch.driverAllowed"));
      router.refresh();
    }
    return r;
  };

  const showMap = Boolean(o.location || o.destination);

  return (
    <div className="dispatch">
      <Link href={`/jobs/${o.job.id}`} className="field-back">
        {t("field.dispatch.back")}
      </Link>
      <h1 className="field-title">{t("field.dispatch.title", { number: o.job.job_number })}</h1>
      {!o.job.is_open ? (
        <p className="field-note field-note--warn">{t("field.dispatch.notOpen")}</p>
      ) : null}
      {o.job.trip_id ? (
        <div className="field-dialog-actions">
          <p className="field-hint">{t("field.dispatch.trip")}</p>
          <Link
            className="jobs-link-button jobs-link-button--quiet"
            href={`/jobs/trip/${o.job.trip_id}`}
          >
            {t("jobs.trip.open")}
          </Link>
        </div>
      ) : null}
      {error ? (
        <p className="field-note field-note--error" role="alert">
          {heldUpBy ? (
            <>
              {t("jobs.trip.heldUp", {
                number: heldUpBy.number,
                reason: t(`field.errors.${error}`),
              })}{" "}
              <Link
                className="jobs-link-button jobs-link-button--quiet"
                href={`/jobs/${heldUpBy.id}`}
              >
                {t("jobs.trip.openOrder", { number: heldUpBy.number })}
              </Link>
            </>
          ) : error === "fields_missing" && missing[0] ? (
            <>
              {fillFirst(missing)}{" "}
              <Link
                className="jobs-link-button jobs-link-button--quiet"
                href={`/jobs/${o.job.id}#${fieldBoxId(missing[0].id)}`}
              >
                {t("field.dispatch.fillNow")}
              </Link>
            </>
          ) : (
            t(`field.errors.${error}`)
          )}
          {error === "driver_cash_limit" && driverLimit ? (
            <>
              {" "}
              <Button size="sm" variant="secondary" onClick={() => setAllowOpen(true)}>
                {t("money.panel.allowDriver")}
              </Button>
            </>
          ) : null}
        </p>
      ) : null}
      {allowOpen && driverLimit ? (
        <DriverLimitDialog
          jobId={o.job.id}
          info={driverLimit.info}
          money={(n) => formats.money(n, driverLimit.currency)}
          initialDriverId={
            driverLimit.info.drivers.some((d) => d.id === external) ? external : undefined
          }
          onClose={() => setAllowOpen(false)}
          action={allowDriver}
        />
      ) : null}

      {adding ? (
        <AddDriverDialog
          jobId={o.job.id}
          countryCode={countryCode}
          onClose={() => setAdding(false)}
          onChoose={(d) => {
            // Another desk may have added them after this page was read.
            setAdded((cur) => [...cur, d]);
            setExternal(d.id);
            setAdding(false);
          }}
          onAdded={(d) => {
            setAdded((cur) => [...cur, d]);
            setExternal(d.id);
            setAdding(false);
            toast.success(t("field.dispatch.driverAdded", { name: d.name }));
            router.refresh();
          }}
        />
      ) : null}

      <div className="dispatch-grid">
        <Card title={t("field.dispatch.open")}>
          <div className="dispatch-form">
            <Field label={t("field.dispatch.transport")} required id="dp-transport">
              <Select
                id="dp-transport"
                value={transport}
                onChange={(e) => setTransport(e.target.value)}
                options={o.transport.map((x) => ({ value: x.id, label: x.name }))}
              />
            </Field>

            {isExternal ? (
              <>
                <Field label={t("field.dispatch.externalDriver")} required id="dp-external">
                  <Select
                    id="dp-external"
                    value={external}
                    onChange={(e) => setExternal(e.target.value)}
                    options={[
                      choose,
                      ...externals.map((d) => ({
                        value: d.id,
                        label: `${d.name} · ${d.vehicle_number}`,
                      })),
                    ]}
                  />
                </Field>
                <div>
                  <Button size="sm" variant="secondary" onClick={() => setAdding(true)}>
                    {t("field.dispatch.addDriver")}
                  </Button>
                </div>
                {customerPaysDelivery ? null : (
                  <p className="field-note field-note--warn">
                    {t("field.dispatch.externalNotice")}
                  </p>
                )}
                <p className="field-hint">{t("field.dispatch.externalNoLink")}</p>
              </>
            ) : (
              <Field label={t("field.dispatch.assigned")} required id="dp-assigned">
                <Select
                  id="dp-assigned"
                  value={assigned}
                  onChange={(e) => {
                    setAssigned(e.target.value);
                    setTeam((cur) => cur.filter((x) => x !== e.target.value));
                  }}
                  options={[choose, ...o.staff.map((s) => ({ value: s.id, label: s.name }))]}
                />
              </Field>
            )}

            {needsDriver ? (
              <>
                <Field
                  label={t("field.dispatch.vehicle")}
                  required
                  id="dp-vehicle"
                  hint={o.vehicles.length ? undefined : t("field.dispatch.noVehicles")}
                >
                  <Select
                    id="dp-vehicle"
                    value={vehicle}
                    onChange={(e) => setVehicle(e.target.value)}
                    options={[
                      choose,
                      ...o.vehicles.map((v) => ({
                        value: v.id,
                        label: `${v.name} · ${v.vehicle_number}`,
                      })),
                    ]}
                  />
                </Field>
                {clashIsNew ? (
                  <>
                    <p className="field-note field-note--warn" role="alert">
                      {t("field.dispatch.clash", { number: clash ?? "" })}
                    </p>
                    <Field
                      label={t("field.dispatch.clashReason")}
                      hint={t("field.dispatch.clashReasonHint")}
                      required
                      id="dp-reason"
                    >
                      <Input
                        id="dp-reason"
                        value={reason}
                        maxLength={300}
                        onChange={(e) => setReason(e.target.value)}
                      />
                    </Field>
                  </>
                ) : null}
                <Field label={t("field.dispatch.driver")} required id="dp-driver">
                  <Select
                    id="dp-driver"
                    value={driver}
                    onChange={(e) => setDriver(e.target.value)}
                    options={[choose, ...o.drivers.map((d) => ({ value: d.id, label: d.name }))]}
                  />
                </Field>
              </>
            ) : null}

            {!isExternal && o.workspace.is_team_allowed && teamChoices.length ? (
              <fieldset className="dispatch-fieldset">
                <legend className="field-section__title">{t("field.dispatch.team")}</legend>
                <p className="field-hint">{t("field.dispatch.teamHint")}</p>
                <ToggleList
                  items={teamChoices.map((s) => ({
                    id: s.id,
                    label: s.name,
                    checked: team.includes(s.id),
                  }))}
                  onChange={(id, on) =>
                    setTeam((cur) => (on ? [...cur, id] : cur.filter((x) => x !== id)))
                  }
                  onSetAll={(on) => setTeam(on ? teamChoices.map((s) => s.id) : [])}
                />
              </fieldset>
            ) : null}

            {!isExternal && o.workspace.is_lead_worker_used && (assigned || team.length) ? (
              <Field label={t("field.dispatch.lead")} id="dp-lead">
                <Select
                  id="dp-lead"
                  value={leadNow}
                  onChange={(e) => setLead(e.target.value)}
                  options={[
                    ...(leadNow ? [] : [choose]),
                    ...o.staff
                      .filter((s) => s.id === assigned || team.includes(s.id))
                      .map((s) => ({ value: s.id, label: s.name })),
                  ]}
                />
              </Field>
            ) : null}

            <p className="field-hint">
              {t("field.dispatch.distanceLine", {
                value:
                  o.distance_km === null
                    ? t("field.dispatch.distanceUnknown")
                    : t("field.dispatch.distanceValue", { km: o.distance_km }),
              })}
            </p>

            <div className="field-dialog-actions">
              {o.workspace.has_dispatched_stage ? (
                <>
                  <ActionButton
                    variant="secondary"
                    onAction={() => save(false)}
                    doneLabel={false}
                    disabled={busy || !o.job.is_open}
                  >
                    {t("field.dispatch.saveOnly")}
                  </ActionButton>
                  <ActionButton
                    variant="primary"
                    onAction={() => save(true)}
                    doneLabel={false}
                    disabled={busy || !o.job.is_open}
                  >
                    {t("field.dispatch.save")}
                  </ActionButton>
                </>
              ) : (
                <ActionButton
                  variant="primary"
                  onAction={() => save(false)}
                  doneLabel={false}
                  disabled={busy || !o.job.is_open}
                >
                  {t("field.dispatch.saveOnly")}
                </ActionButton>
              )}
            </div>
          </div>
        </Card>

        <div className="dispatch-side">
          <Card title={t("field.dispatch.linkTitle")}>
            <div className="dispatch-form">
              <p className="field-hint">
                {o.link.allowed
                  ? o.link.live
                    ? t("field.dispatch.linkLive")
                    : t("field.dispatch.linkReady")
                  : isExternal || o.job.external_driver_id
                    ? t("field.dispatch.externalNoLink")
                    : t("field.dispatch.linkNotReady")}
              </p>
              {o.link.allowed ? (
                <div className="field-dialog-actions">
                  <ActionButton
                    actsAtOnce
                    variant="primary"
                    onAction={sendLink}
                    disabled={busy}
                    doneLabel={false}
                  >
                    {t("field.dispatch.sendLink")}
                  </ActionButton>
                  {link ? (
                    <Button variant="secondary" onClick={copy}>
                      {t("field.dispatch.copyLink")}
                    </Button>
                  ) : null}
                  {trackingSms ? (
                    <LinkSmsButton
                      jobId={o.job.id}
                      kind="tracking"
                      send={trackingSms}
                      onSent={() => {
                        // The SMS made a new link: the one shown here (if any) no longer works.
                        setLink(null);
                        router.refresh();
                      }}
                    />
                  ) : null}
                </div>
              ) : null}
              {link ? <p className="dispatch-link">{link}</p> : null}
            </div>
          </Card>

          <Card title={t("field.dispatch.mapTitle")}>
            {showMap ? (
              <MapOnce countMap={countMap}>
                <LiveMap
                  driver={o.location}
                  destination={o.destination}
                  label={t(
                    o.destination?.is_area
                      ? "field.tracking.mapLabelArea"
                      : "field.tracking.mapLabel",
                  )}
                />
              </MapOnce>
            ) : null}
            {o.destination?.is_area ? (
              <p className="field-hint">{t("field.dispatch.areaHint")}</p>
            ) : null}
            <p className="field-hint">
              {o.location
                ? t("field.dispatch.lastSeen", {
                    time: formats.time(o.location.recorded_at),
                  })
                : t("field.dispatch.mapNone")}
            </p>
          </Card>
        </div>
      </div>
    </div>
  );
}

/** Counts one map load for the company when a staff map is first shown (Phase 1 section 8.4). */
function MapOnce({
  countMap,
  children,
}: {
  countMap: () => Promise<void>;
  children: React.ReactNode;
}) {
  const done = useRef(false);
  useEffect(() => {
    if (done.current) return;
    done.current = true;
    void countMap().catch(() => undefined);
  }, [countMap]);
  return <>{children}</>;
}
