"use client";
import { takeKey } from "@/core/idempotency/keyed";

import { useEffect, useState } from "react";
import { ActionButton, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  DEFAULT_SOUND,
  REPEAT_MINUTES,
  SOUND_KEYS,
  isSoundKey,
  type SoundKey,
} from "../sound/sounds";
import {
  deviceSoundPref,
  playSound,
  setDeviceSoundPref,
  soundSupported,
  unlock,
} from "../sound/player";
import type { LeadSoundWorkspace } from "../server/data";
import "./messaging.css";

/** The columns this screen saves on a workspace (DL-175; the repeat reuses DL-136's reminder). */
export interface LeadSoundPatch {
  is_pending_sound_on: boolean;
  pending_sound: SoundKey;
  pending_sound_volume: number;
  is_pending_reminder_on: boolean;
  pending_reminder_minutes: number;
}

export type LeadSoundSave = (
  workspaceId: string,
  patch: LeadSoundPatch,
) => Promise<{ ok: true } | { ok: false }>;

/** Saves through the settings door (/api/settings) as the signed-in person; the database checks
 * the right to manage settings and every value again (RLS and column checks). */
export const saveThroughSettings: LeadSoundSave = async (workspaceId, patch) => {
  const payload = { op: "update", table: "workspaces", id: workspaceId, patch };
  const one = takeKey("settings", payload);
  try {
    const res = await fetch("/api/settings", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ ...payload, requestKey: one.key }),
    });
    one.answered();
    return res.ok ? { ok: true } : { ok: false };
  } catch {
    return { ok: false };
  }
};

const soundName = (key: SoundKey) => t(`messaging.sound.names.${key}`);
const minutesLabel = (n: number) =>
  n === 1 ? t("messaging.sound.minute") : t("messaging.sound.minutes", { n });

function WorkspaceSound({
  ws,
  canEdit,
  save,
}: {
  ws: LeadSoundWorkspace;
  canEdit: boolean;
  save: LeadSoundSave;
}) {
  const [on, setOn] = useState(ws.isSoundOn);
  const [sound, setSound] = useState<SoundKey>(isSoundKey(ws.sound) ? ws.sound : DEFAULT_SOUND);
  const [volume, setVolume] = useState(ws.volume);
  const [repeat, setRepeat] = useState(ws.isRepeatOn);
  const [every, setEvery] = useState(ws.repeatMinutes);
  const [state, setState] = useState<"idle" | "busy" | "saved" | "error">("idle");
  const changed = () => setState("idle");
  const name = ws.name;
  // A stored interval outside the list still shows as itself.
  const minutes = (REPEAT_MINUTES as readonly number[]).includes(every)
    ? [...REPEAT_MINUTES]
    : [...REPEAT_MINUTES, every].sort((a, b) => a - b);

  return (
    <section className="msg-panel" aria-label={name}>
      <h2 className="msg-panel__title">{t("messaging.sound.workspace", { name })}</h2>
      {!ws.isPendingLeadsOn ? (
        <p className="msg-note">{t("messaging.sound.pendingOff")}</p>
      ) : (
        <>
          <Toggle
            label={`${name}: ${t("messaging.sound.on")}`}
            checked={on}
            disabled={!canEdit}
            onChange={(n) => {
              setOn(n);
              changed();
            }}
          />
          {on ? (
            <div className="msg-sound-row">
              <Field label={`${name}: ${t("messaging.sound.sound")}`}>
                <Select
                  value={sound}
                  disabled={!canEdit}
                  onChange={(e) => {
                    if (isSoundKey(e.target.value)) setSound(e.target.value);
                    changed();
                  }}
                  options={SOUND_KEYS.map((k) => ({ value: k, label: soundName(k) }))}
                />
              </Field>
              <ActionButton
                doneLabel={false}
                variant="secondary"
                onAction={async () => {
                  // Already allowed: play at once. Otherwise this tap is the one that allows it.
                  if (!playSound(sound, volume) && (await unlock())) playSound(sound, volume);
                }}
              >
                {t("messaging.sound.previewLabel", { sound: soundName(sound) })}
              </ActionButton>
              <Field label={`${name}: ${t("messaging.sound.volume")}`}>
                <Input
                  type="range"
                  min={10}
                  max={100}
                  step={10}
                  value={volume}
                  disabled={!canEdit}
                  aria-valuetext={t("messaging.sound.volumeValue", { n: volume })}
                  onChange={(e) => {
                    setVolume(Number(e.target.value));
                    changed();
                  }}
                />
              </Field>
              <span className="msg-note" aria-hidden="true">
                {t("messaging.sound.volumeValue", { n: volume })}
              </span>
            </div>
          ) : null}
          <Toggle
            label={`${name}: ${t("messaging.sound.repeat")}`}
            hint={t("messaging.sound.repeatHint")}
            checked={repeat}
            disabled={!canEdit}
            onChange={(n) => {
              setRepeat(n);
              changed();
            }}
          />
          {repeat ? (
            <div className="msg-sound-row">
              <Field label={`${name}: ${t("messaging.sound.every")}`}>
                <Select
                  value={String(every)}
                  disabled={!canEdit}
                  onChange={(e) => {
                    setEvery(Number(e.target.value));
                    changed();
                  }}
                  options={minutes.map((n) => ({ value: String(n), label: minutesLabel(n) }))}
                />
              </Field>
            </div>
          ) : null}
          {canEdit ? (
            <div className="msg-sound-row">
              <ActionButton
                doneLabel={false}
                variant="primary"
                aria-label={`${name}: ${t("messaging.sound.save")}`}
                disabled={state === "busy"}
                onAction={async () => {
                  setState("busy");
                  try {
                    const r = await save(ws.id, {
                      is_pending_sound_on: on,
                      pending_sound: sound,
                      pending_sound_volume: volume,
                      is_pending_reminder_on: repeat,
                      pending_reminder_minutes: every,
                    });
                    setState(r.ok ? "saved" : "error");
                  } catch {
                    setState("error");
                  }
                }}
              >
                {t("messaging.sound.save")}
              </ActionButton>
              {state === "saved" ? (
                <p className="msg-note" role="status">
                  {t("messaging.sound.saved")}
                </p>
              ) : null}
              {state === "error" ? (
                <p className="msg-errors" role="alert">
                  {t("messaging.sound.error")}
                </p>
              ) : null}
            </div>
          ) : null}
        </>
      )}
    </section>
  );
}

function DeviceSound({ test }: { test: { key: SoundKey; volume: number } }) {
  const [supported, setSupported] = useState(true);
  const [on, setOn] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  useEffect(() => {
    // Read after mounting: the server has no browser storage.
    const id = window.setTimeout(() => {
      setSupported(soundSupported());
      setOn(deviceSoundPref() === "on");
    }, 0);
    return () => window.clearTimeout(id);
  }, []);
  if (!supported) {
    return (
      <section className="msg-panel">
        <h2 className="msg-panel__title">{t("messaging.sound.deviceTitle")}</h2>
        <p className="msg-note">{t("messaging.sound.unsupported")}</p>
      </section>
    );
  }
  return (
    <section className="msg-panel">
      <h2 className="msg-panel__title">{t("messaging.sound.deviceTitle")}</h2>
      <Toggle
        label={t("messaging.sound.deviceLabel")}
        hint={t("messaging.sound.deviceHint")}
        checked={on}
        onChange={(n) => {
          setOn(n);
          setDeviceSoundPref(n);
        }}
      />
      <div className="msg-sound-row">
        <ActionButton
          doneLabel={false}
          variant="secondary"
          onAction={async () => {
            const played =
              playSound(test.key, test.volume) ||
              ((await unlock()) && playSound(test.key, test.volume));
            setNote(played ? t("messaging.sound.testPlayed") : t("messaging.sound.blocked"));
          }}
        >
          {t("messaging.sound.test")}
        </ActionButton>
        {note ? (
          <p className="msg-note" role="status">
            {note}
          </p>
        ) : null}
      </div>
    </section>
  );
}

/** Settings, Pending lead sound: per workspace sound, volume and repeat, plus this device's switch. */
export function LeadSoundScreen({
  workspaces,
  canEdit,
  save,
}: {
  workspaces: LeadSoundWorkspace[];
  canEdit: boolean;
  save?: LeadSoundSave;
}) {
  const first = workspaces.find((w) => w.isPendingLeadsOn && w.isSoundOn);
  const test = {
    key: first && isSoundKey(first.sound) ? first.sound : DEFAULT_SOUND,
    volume: first?.volume ?? 80,
  };
  return (
    <div className="app-stack">
      <PageHeader title={t("messaging.sound.title")} breadcrumbs={[t("settings.nav.group")]} />
      <p className="msg-note">{t("messaging.sound.intro")}</p>
      {!canEdit ? <p className="msg-note">{t("messaging.sound.readOnly")}</p> : null}
      <DeviceSound test={test} />
      {workspaces.map((ws) => (
        <WorkspaceSound key={ws.id} ws={ws} canEdit={canEdit} save={save ?? saveThroughSettings} />
      ))}
    </div>
  );
}
