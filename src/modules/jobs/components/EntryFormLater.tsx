"use client";

// The parts of the first entry form that come after the page itself (DL-6240, FirstEntryForm.tsx).
import { useEffect, useState } from "react";
import { Button, Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { Segmented } from "@/modules/customers/components/Segmented";
import { EntryLocation } from "@/modules/locate/components/EntryLocation";
import { DEFER_REASONS, type LocationKind, type WorkspaceOption } from "../model";
import type { EntryExtraActions, EntryExtras } from "../entry-extras";
import { Step } from "./EntryFormParts";
import { EntryFieldBox, EntryPhotos, EntrySlot } from "./EntryExtrasParts";
import { MapLinkButtons } from "./MapLinkButtons";

/** Seconds the "this makes a trip" warning keeps Continue switched off, so it is read. */
const TRIP_WARNING_SECONDS = 5;

/** How the place of the order came: a map link, a link sent to the customer, or later. */
export function EntryLocationSection({
  kinds,
  kind,
  onKind,
  savedLink,
  link,
  onLink,
  linkProblem,
  showProblems,
  isLead,
  branchId,
  mobile,
  locate,
  savedPoint,
  onRequest,
  mustSend,
}: {
  kinds: readonly LocationKind[];
  kind: LocationKind | null;
  onKind: (kind: LocationKind) => void;
  /** The map link the chosen address already has. */
  savedLink: string | null;
  link: string;
  onLink: (link: string) => void;
  linkProblem: "location_link_invalid" | null;
  showProblems: boolean;
  isLead: boolean;
  branchId: string;
  mobile: string | null;
  locate?: { on: boolean; countryCode: string };
  savedPoint: Parameters<typeof EntryLocation>[0]["saved"];
  onRequest: Parameters<typeof EntryLocation>[0]["onRequest"];
  /** The location link was chosen and not sent yet. */
  mustSend: boolean;
}) {
  const linkTyped = link.trim();
  return (
    <section className="jobs-panel jobs-panel--half" aria-labelledby="entry-location">
      <h2 id="entry-location" className="jobs-panel__title">
        <Step n={4} />
        <span>{t("jobs.entry.locationTitle")}</span>
      </h2>
      <Field
        label={t("jobs.entry.locationKind")}
        required
        error={
          showProblems && !kind
            ? t("jobs.entry.locationChoose", {
                choices: new Intl.ListFormat("en-GB", { type: "disjunction" }).format(
                  kinds.map((k) => t(`jobs.locationKind.${k}`)),
                ),
              })
            : undefined
        }
      >
        <Segmented<LocationKind>
          label={t("jobs.entry.locationKind")}
          value={kind ?? ("" as LocationKind)}
          onChange={onKind}
          options={kinds.map((k) => ({
            value: k,
            label: t(`jobs.locationKind.${k}`),
          }))}
        />
      </Field>
      {kind === "map_link" && savedLink && !linkTyped ? (
        <p className="jobs-muted jobs-entry__link">
          {t("jobs.entry.locationSaved")} <span className="jobs-break">{savedLink}</span>
        </p>
      ) : null}
      {kind === "map_link" && !savedLink ? (
        <Field
          label={t("jobs.entry.locationLink")}
          required
          hint={isLead ? t("jobs.entry.locationLinkLead") : t("jobs.entry.locationLinkHint")}
          error={showProblems && linkProblem ? t(`jobs.errors.${linkProblem}`) : undefined}
        >
          <Input
            value={link}
            type="url"
            inputMode="url"
            maxLength={2000}
            onChange={(e) => onLink(e.target.value)}
          />
        </Field>
      ) : null}
      {kind === "map_link" && !savedLink ? <MapLinkButtons onPaste={onLink} /> : null}
      {locate ? (
        <EntryLocation
          key={branchId}
          branchId={branchId}
          mobile={mobile}
          countryCode={locate.countryCode}
          showSender={kind === "location_link" && locate.on}
          typedLink={kind === "map_link" ? linkTyped || savedLink : savedLink}
          saved={savedPoint}
          onRequest={onRequest}
        />
      ) : null}
      {showProblems && mustSend ? (
        <p className="locate-error" role="alert" data-save-problem>
          {t("locate.entry.sendFirst")}
        </p>
      ) : null}
      <p className="jobs-muted">
        {isLead ? t("jobs.entry.locationLockedLead") : t("jobs.entry.locationLocked")}
      </p>
    </section>
  );
}

/** What each chosen workspace asks for itself: its slot, its own boxes, and photos of the request. */
export function EntryOwnDetails({
  workspaces,
  slotted,
  branchId,
  day,
  filled,
  onChange,
  room,
  showProblems,
  loadSlots,
}: {
  workspaces: WorkspaceOption[];
  slotted: WorkspaceOption[];
  branchId: string;
  day: string;
  filled: EntryExtras;
  onChange: (next: (now: EntryExtras) => EntryExtras) => void;
  room: number;
  showProblems: boolean;
  loadSlots: EntryExtraActions["loadSlots"];
}) {
  return (
    <>
      {slotted.map((w) => (
        <EntrySlot
          key={w.id}
          title={
            workspaces.length > 1
              ? t("jobs.entry.slotFor", { workspace: w.name })
              : t("jobs.entry.slot")
          }
          branchId={branchId}
          workspaceId={w.id}
          day={day}
          value={filled.slots[w.id]}
          load={loadSlots}
          onPick={(startsAt) =>
            onChange((f) => {
              const next = { ...f.slots };
              if (startsAt) next[w.id] = startsAt;
              else delete next[w.id];
              return { ...f, slots: next };
            })
          }
        />
      ))}
      {workspaces.map((w) =>
        w.fields?.length ? (
          <div key={w.id} role="group" aria-label={w.name} className="jobs-entry__own">
            <h3 className="jobs-entry__own-title">
              {t("jobs.entry.details", { workspace: w.name })}
            </h3>
            <div className="cust-form-grid">
              {w.fields.map((f) => (
                <EntryFieldBox
                  key={f.id}
                  field={f}
                  value={filled.values[f.id]}
                  file={filled.files[f.id]}
                  photoFits={room > 0}
                  showProblems={showProblems}
                  onChange={(value) =>
                    onChange((x) => ({ ...x, values: { ...x.values, [f.id]: value } }))
                  }
                  onFile={(file) =>
                    onChange((x) => {
                      const files = { ...x.files };
                      if (file) files[f.id] = file;
                      else delete files[f.id];
                      return { ...x, files };
                    })
                  }
                />
              ))}
            </div>
          </div>
        ) : null,
      )}
      {workspaces.length ? (
        <EntryPhotos
          photos={filled.photos}
          room={room}
          orders={workspaces.length}
          onChange={(photos) => onChange((f) => ({ ...f, photos }))}
        />
      ) : null}
    </>
  );
}

/** Why the customer waits, and the day to call back. */
export function DeferFields({
  today,
  reason,
  onReason,
  callBack,
  onCallBack,
  callBackWrong,
  text,
  onText,
  textMissing,
  offer,
  onOffer,
}: {
  today: string;
  reason: string;
  onReason: (reason: string) => void;
  callBack: string;
  onCallBack: (day: string) => void;
  callBackWrong: boolean;
  text: string;
  onText: (text: string) => void;
  textMissing: boolean;
  offer: string;
  onOffer: (offer: string) => void;
}) {
  return (
    <div className="cust-form-grid">
      <Field label={t("jobs.entry.deferReason")} required>
        <Select
          value={reason}
          onChange={(e) => onReason(e.target.value)}
          options={DEFER_REASONS.map((r) => ({ value: r, label: t(`jobs.defer.${r}`) }))}
        />
      </Field>
      <Field
        label={t("jobs.entry.callBackOn")}
        required
        error={callBackWrong ? t("jobs.errors.defer_invalid") : undefined}
      >
        <Input
          type="date"
          min={today}
          value={callBack}
          onChange={(e) => onCallBack(e.target.value)}
        />
      </Field>
      <Field
        label={t("jobs.entry.deferText")}
        required={reason === "other"}
        error={textMissing ? t("jobs.errors.defer_words_required") : undefined}
      >
        <Input value={text} maxLength={300} onChange={(e) => onText(e.target.value)} />
      </Field>
      <Field label={t("jobs.entry.deferOffer")}>
        <Input value={offer} maxLength={300} onChange={(e) => onOffer(e.target.value)} />
      </Field>
    </div>
  );
}

/** More than one workspace makes one trip with one job each; Continue waits 5 seconds. */
export function TripWarning({
  count,
  onBack,
  onContinue,
}: {
  count: number;
  onBack: () => void;
  onContinue: () => void;
}) {
  const [left, setLeft] = useState(TRIP_WARNING_SECONDS);
  useEffect(() => {
    if (left <= 0) return;
    const id = window.setTimeout(() => setLeft((n) => n - 1), 1000);
    return () => window.clearTimeout(id);
  }, [left]);
  return (
    <Dialog
      open
      title={t("jobs.entry.tripTitle")}
      description={t("jobs.entry.tripBody", { count })}
      onClose={onBack}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onBack}>
            {t("jobs.entry.tripBack")}
          </Button>
          <Button variant="primary" disabled={left > 0} onClick={onContinue}>
            {left > 0 ? t("jobs.entry.tripWait", { seconds: left }) : t("jobs.entry.tripContinue")}
          </Button>
        </div>
      }
    />
  );
}
