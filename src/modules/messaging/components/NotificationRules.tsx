"use client";
import { useMemo, useState } from "react";
import Link from "next/link";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import { Badge, Button, Card, Field, Input, Tabs, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  SAMPLE_VALUES,
  TEXT_LIMITS,
  fillTemplate,
  type Channel,
} from "@/core/notifications/catalogue";
import type { MessagingResult } from "../model";
import type {
  ChannelState,
  EventSettings,
  NotificationSettingsView,
} from "../server/notification-settings";
import "./notification-rules.css";

type SaveSwitch = (input: {
  eventKey: string;
  channel: "push" | "email";
  isOn: boolean;
}) => Promise<MessagingResult<{ event_key: string; channel: string; is_on: boolean }>>;
type SaveText = (input: {
  eventKey: string;
  channel: "in_app" | "email";
  subject?: string | null;
  body?: string | null;
  reset?: boolean;
}) => Promise<MessagingResult<{ is_default: boolean }>>;
type SaveMaster = (
  isOn: boolean,
) => Promise<MessagingResult<{ is_push_on: boolean; is_email_on?: boolean }>>;

export interface ScreenLink {
  navId: string;
  href: string;
  name: string;
}

const eventName = (key: string) => t(`messaging.rules.eventNames.${key}`);
const channelName = (c: Channel) => t(`messaging.rules.channel.${c}`);
const defaultText = (key: string) => {
  const [m, e] = key.split(".");
  return t(`messaging.events.${m}.${e}`, {}).replace(/\s+/g, " ");
};

/**
 * Notifications (standard 6.1 §11.5): two views over the same data. By event (default): the
 * list of events; opening one shows a row per channel with its switch and its text, on one
 * screen. By channel: each channel's company switch, whether it is set up, and the events using
 * it. `mode="texts"` is the Template Master view: texts only (§8.8).
 */
export function NotificationRules({
  view,
  mayManage,
  isOwner,
  screens,
  saveSwitch,
  saveText,
  savePush,
  saveEmail,
  mode = "rules",
}: {
  view: NotificationSettingsView;
  mayManage: boolean;
  isOwner: boolean;
  screens: ScreenLink[];
  saveSwitch: WithKey<SaveSwitch>;
  saveText: WithKey<SaveText>;
  savePush?: WithKey<SaveMaster>;
  saveEmail?: WithKey<SaveMaster>;
  mode?: "rules" | "texts";
}) {
  const [tab, setTab] = useState<"event" | "channel">("event");
  const [events, setEvents] = useState(view.events);
  const [channels, setChannels] = useState(view.channels);
  const [open, setOpen] = useState<string | null>(null);
  const shown = mode === "texts" ? events.filter((e) => e.event.audience === "staff") : events;
  const current = shown.find((e) => e.event.key === open) ?? null;

  const patch = (key: string, ch: Channel, next: Partial<ChannelState>) =>
    setEvents((list) =>
      list.map((e) =>
        e.event.key !== key
          ? e
          : {
              ...e,
              isNew: false,
              channels: e.channels.map((c) => (c.channel === ch ? { ...c, ...next } : c)),
            },
      ),
    );

  return (
    <div className="nr">
      {mode === "rules" ? (
        <Tabs
          items={[
            { id: "event", label: t("messaging.rules.byEvent") },
            { id: "channel", label: t("messaging.rules.byChannel") },
          ]}
          value={tab}
          onChange={(id) => {
            setTab(id as "event" | "channel");
            setOpen(null);
          }}
        />
      ) : null}
      {!mayManage ? <p className="nr-muted">{t("messaging.rules.noRight")}</p> : null}

      {tab === "channel" && mode === "rules" ? (
        <ChannelView
          channels={channels}
          isOwner={isOwner}
          screens={screens}
          savePush={savePush}
          saveEmail={saveEmail}
          onChanged={(ch, isOn) =>
            setChannels((l) => l.map((c) => (c.channel === ch ? { ...c, isOn } : c)))
          }
          onOpenEvent={(k) => {
            setTab("event");
            setOpen(k);
          }}
        />
      ) : current ? (
        <EventPanel
          item={current}
          mode={mode}
          mayManage={mayManage}
          screens={screens}
          saveSwitch={saveSwitch}
          saveText={saveText}
          onBack={() => setOpen(null)}
          onChanged={(ch, next) => patch(current.event.key, ch, next)}
        />
      ) : (
        <EventList items={shown} mode={mode} onOpen={setOpen} />
      )}
    </div>
  );
}

function EventList({
  items,
  mode,
  onOpen,
}: {
  items: EventSettings[];
  mode: "rules" | "texts";
  onOpen: (key: string) => void;
}) {
  const groups: [string, EventSettings[]][] = [
    ["staffGroup", items.filter((e) => e.event.audience === "staff")],
    ["customerGroup", items.filter((e) => e.event.audience === "customer")],
  ];
  return (
    <>
      {groups
        .filter(([, list]) => list.length > 0)
        .map(([group, list]) => (
          <Card key={group} title={t(`messaging.rules.${group}`)} flush>
            <ul className="nr-list">
              {list.map((e) => (
                <li key={e.event.key}>
                  <button type="button" className="nr-row" onClick={() => onOpen(e.event.key)}>
                    <span className="nr-row__name">
                      {eventName(e.event.key)}
                      {e.isNew ? <Badge tone="info">{t("messaging.rules.newBadge")}</Badge> : null}
                    </span>
                    <span className="nr-row__chips">
                      {e.channels
                        .filter(
                          (c) =>
                            mode === "rules" || c.channel === "in_app" || c.channel === "email",
                        )
                        .map((c) => (
                          <span
                            key={c.channel}
                            className="nr-chip"
                            data-on={
                              mode === "texts" ? (c.text ? "true" : "false") : String(c.isOn)
                            }
                          >
                            {channelName(c.channel)}
                          </span>
                        ))}
                    </span>
                  </button>
                </li>
              ))}
            </ul>
          </Card>
        ))}
    </>
  );
}

function EventPanel({
  item,
  mode,
  mayManage,
  screens,
  saveSwitch,
  saveText,
  onBack,
  onChanged,
}: {
  item: EventSettings;
  mode: "rules" | "texts";
  mayManage: boolean;
  screens: ScreenLink[];
  saveSwitch: WithKey<SaveSwitch>;
  saveText: WithKey<SaveText>;
  onBack: () => void;
  onChanged: (ch: Channel, next: Partial<ChannelState>) => void;
}) {
  const ev = item.event;
  const rows = item.channels.filter(
    (c) => mode === "rules" || c.channel === "in_app" || c.channel === "email",
  );
  return (
    <Card
      title={eventName(ev.key)}
      subtitle={ev.audience === "staff" ? defaultText(ev.key) : undefined}
      actions={
        <Button variant="ghost" size="sm" onClick={onBack}>
          {t("messaging.rules.back")}
        </Button>
      }
    >
      <div className="nr-panel">
        {rows.map((c) => (
          <ChannelRow
            key={c.channel}
            eventKey={ev.key}
            placeholders={ev.placeholders}
            state={c}
            mode={mode}
            mayManage={mayManage}
            elsewhere={
              ev.audience === "customer"
                ? screens.find(
                    (s) => s.navId === ev.managedAt?.[c.channel as "sms" | "whatsapp_link"],
                  )
                : undefined
            }
            saveSwitch={saveSwitch}
            saveText={saveText}
            onChanged={(next) => onChanged(c.channel, next)}
          />
        ))}
      </div>
    </Card>
  );
}

function ChannelRow({
  eventKey,
  placeholders,
  state,
  mode,
  mayManage,
  elsewhere,
  saveSwitch,
  saveText,
  onChanged,
}: {
  eventKey: string;
  placeholders: readonly string[];
  state: ChannelState;
  mode: "rules" | "texts";
  mayManage: boolean;
  elsewhere?: ScreenLink;
  saveSwitch: WithKey<SaveSwitch>;
  saveText: WithKey<SaveText>;
  onChanged: (next: Partial<ChannelState>) => void;
}) {
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  const ch = state.channel;
  const editable = ch === "in_app" || ch === "email";

  const flip = async (next: boolean) => {
    if (ch !== "push" && ch !== "email") return;
    setBusy(true);
    setNote(null);
    const r = await keyed(saveSwitch)({ eventKey, channel: ch, isOn: next }).catch(() => null);
    setBusy(false);
    if (r?.ok) {
      onChanged({ isOn: r.data.is_on });
      setNote(t("messaging.rules.saved"));
    } else setNote(r && !r.ok ? t(`messaging.errors.${r.errors[0]}`) : t("messaging.rules.failed"));
  };

  return (
    <section className="nr-channel" aria-label={channelName(ch)}>
      <div className="nr-channel__head">
        <strong>{channelName(ch)}</strong>
        {mode === "rules" ? (
          ch === "in_app" ? (
            <span className="nr-muted">{t("messaging.rules.alwaysOn")}</span>
          ) : state.switchable ? (
            <Toggle
              checked={state.isOn}
              disabled={!mayManage || busy}
              onChange={(next) => void flip(next)}
              ariaLabel={`${eventName(eventKey)}: ${channelName(ch)}`}
            />
          ) : elsewhere ? (
            <Link className="hd-focusable" href={elsewhere.href}>
              {t("messaging.rules.openScreen", { screen: elsewhere.name })}
            </Link>
          ) : null
        ) : null}
      </div>
      {ch === "push" ? <p className="nr-muted">{t("messaging.rules.pushUsesInApp")}</p> : null}
      {elsewhere ? (
        <p className="nr-muted">{t("messaging.rules.setElsewhere", { screen: elsewhere.name })}</p>
      ) : null}
      {editable ? (
        <TextEditor
          eventKey={eventKey}
          channel={ch}
          placeholders={placeholders}
          own={state.text}
          mayManage={mayManage}
          saveText={saveText}
          onSaved={(text) => onChanged({ text })}
        />
      ) : null}
      <p role="status" aria-live="polite" className="nr-note">
        {note}
      </p>
    </section>
  );
}

function TextEditor({
  eventKey,
  channel,
  placeholders,
  own,
  mayManage,
  saveText,
  onSaved,
}: {
  eventKey: string;
  channel: "in_app" | "email";
  placeholders: readonly string[];
  own: { subject: string | null; body: string } | null;
  mayManage: boolean;
  saveText: WithKey<SaveText>;
  onSaved: (text: { subject: string | null; body: string } | null) => void;
}) {
  const fallback = defaultText(eventKey);
  const [subject, setSubject] = useState(own?.subject ?? "");
  const [body, setBody] = useState(own?.body ?? fallback);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  const max = channel === "in_app" ? TEXT_LIMITS.in_app : TEXT_LIMITS.email_body;
  const preview = useMemo(() => fillTemplate(body, SAMPLE_VALUES), [body]);
  const id = `nr-${eventKey.replace(".", "-")}-${channel}`;

  const run = async (reset: boolean) => {
    setBusy(true);
    setNote(null);
    const r = await keyed(saveText)(
      reset
        ? { eventKey, channel, reset: true }
        : { eventKey, channel, body, subject: channel === "email" ? subject : null },
    ).catch(() => null);
    setBusy(false);
    if (r?.ok) {
      if (reset) {
        setBody(fallback);
        setSubject("");
        onSaved(null);
      } else onSaved({ subject: channel === "email" ? subject || null : null, body });
      setNote(t("messaging.rules.saved"));
    } else setNote(r && !r.ok ? t(`messaging.errors.${r.errors[0]}`) : t("messaging.rules.failed"));
  };

  return (
    <div className="nr-editor">
      <p className="nr-muted">
        {own ? t("messaging.rules.ownText") : t("messaging.rules.defaultText")}
      </p>
      {channel === "email" ? (
        <Field label={t("messaging.rules.subject")}>
          <Input
            value={subject}
            maxLength={TEXT_LIMITS.email_subject}
            disabled={!mayManage || busy}
            onChange={(e) => setSubject(e.target.value)}
          />
        </Field>
      ) : null}
      <div className="nr-editor__grid">
        <Field label={t("messaging.rules.body")}>
          <textarea
            id={id}
            className="nr-textarea"
            rows={channel === "in_app" ? 3 : 6}
            value={body}
            maxLength={max}
            disabled={!mayManage || busy}
            onChange={(e) => setBody(e.target.value)}
          />
          <span className="nr-muted" aria-live="polite">
            {t("messaging.rules.count", { n: body.length, max })}
          </span>
        </Field>
        <aside className="nr-placeholders" aria-label={t("messaging.rules.placeholders")}>
          <strong>{t("messaging.rules.placeholders")}</strong>
          {placeholders.length ? (
            <ul>
              {placeholders.map((p) => (
                <li key={p}>
                  <button
                    type="button"
                    className="nr-ph hd-focusable"
                    disabled={!mayManage || busy}
                    onClick={() => setBody((b) => `${b}{${p}}`)}
                  >{`{${p}}`}</button>
                </li>
              ))}
            </ul>
          ) : (
            <p className="nr-muted">{t("messaging.rules.noPlaceholders")}</p>
          )}
        </aside>
      </div>
      <div className="nr-preview">
        <span className="nr-muted">{t("messaging.rules.preview")}</span>
        {channel === "email" && subject ? (
          <strong>{fillTemplate(subject, SAMPLE_VALUES)}</strong>
        ) : null}
        <p>{preview}</p>
      </div>
      {mayManage ? (
        <div className="nr-actions">
          <Button variant="primary" size="sm" disabled={busy} onClick={() => void run(false)}>
            {t("messaging.rules.save")}
          </Button>
          <Button variant="ghost" size="sm" disabled={busy || !own} onClick={() => void run(true)}>
            {t("messaging.rules.reset")}
          </Button>
        </div>
      ) : null}
      <p role="status" aria-live="polite" className="nr-note">
        {note}
      </p>
    </div>
  );
}

function ChannelView({
  channels,
  isOwner,
  screens,
  savePush,
  saveEmail,
  onChanged,
  onOpenEvent,
}: {
  channels: NotificationSettingsView["channels"];
  isOwner: boolean;
  screens: ScreenLink[];
  savePush?: WithKey<SaveMaster>;
  saveEmail?: WithKey<SaveMaster>;
  onChanged: (ch: Channel, isOn: boolean) => void;
  onOpenEvent: (key: string) => void;
}) {
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  const flip = async (ch: "push" | "email", next: boolean) => {
    const save = ch === "push" ? savePush : saveEmail;
    if (!save) return;
    setBusy(true);
    setNote(null);
    const r = await keyed(save)(next).catch(() => null);
    setBusy(false);
    if (r?.ok) {
      onChanged(ch, ch === "push" ? r.data.is_push_on : r.data.is_email_on !== false);
      setNote(t("messaging.rules.saved"));
    } else setNote(t("messaging.rules.failed"));
  };
  const elsewhere = (c: Channel) =>
    screens.find((s) => s.navId === (c === "sms" ? "settings-sms" : "messaging-settings"));
  return (
    <div className="nr-channels">
      {!isOwner ? <p className="nr-muted">{t("messaging.rules.masterOwner")}</p> : null}
      {channels.map((c) => (
        <Card key={c.channel} title={channelName(c.channel)}>
          <div className="nr-channel__head">
            {c.channel === "in_app" ? (
              <span className="nr-muted">{t("messaging.rules.alwaysOn")}</span>
            ) : c.channel === "push" || c.channel === "email" ? (
              <Toggle
                checked={c.isOn}
                disabled={!isOwner || busy}
                onChange={(next) => void flip(c.channel as "push" | "email", next)}
                ariaLabel={channelName(c.channel)}
              />
            ) : elsewhere(c.channel) ? (
              <Link className="hd-focusable" href={elsewhere(c.channel)!.href}>
                {t("messaging.rules.openScreen", { screen: elsewhere(c.channel)!.name })}
              </Link>
            ) : null}
            <Badge tone={c.isReady ? "brand" : "warn"}>
              {c.isReady ? t("messaging.rules.ready") : t("messaging.rules.notReady")}
            </Badge>
          </div>
          <p className="nr-muted">{t("messaging.rules.usedBy", { count: c.events.length })}</p>
          <ul className="nr-tags">
            {c.events.map((k) => (
              <li key={k}>
                <button
                  type="button"
                  className="nr-tag hd-focusable"
                  onClick={() => onOpenEvent(k)}
                >
                  {eventName(k)}
                </button>
              </li>
            ))}
          </ul>
        </Card>
      ))}
      <p role="status" aria-live="polite" className="nr-note">
        {note}
      </p>
    </div>
  );
}
