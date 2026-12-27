"use client";
import { answered } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Button, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  SMS_EVENTS,
  segmentsOf,
  templateProblems,
  type SmsErrorKey,
  type SmsLanguage,
  type SmsResult,
  type SmsTemplate,
} from "../model";
import type { TemplateInput } from "../server/platform-actions";
import { SmsErrors } from "./Feedback";
import "./sms.css";
import { useFormats } from "@/core/regional/RegionalProvider";

/**
 * Super admin: the DLT-registered SMS texts (section 3.1). A text is pasted exactly as registered,
 * with {#var#} where each value goes; it never changes afterwards (a new text replaces it). One text
 * per kind and language is on; switching one on switches the other off.
 */
export function TemplatesPanel({
  templates,
  add,
  toggle,
}: {
  templates: SmsTemplate[];
  add: (i: TemplateInput) => Promise<SmsResult<{ template_id: string }>>;
  toggle: (i: {
    templateId: string;
    isActive: boolean;
  }) => Promise<SmsResult<{ template_id: string; is_active: boolean }>>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [event, setEvent] = useState<string>(SMS_EVENTS[0]);
  const [language, setLanguage] = useState<SmsLanguage>("en");
  const [dltId, setDltId] = useState("");
  const [body, setBody] = useState("");
  const [errors, setErrors] = useState<SmsErrorKey[]>([]);
  const [listErrors, setListErrors] = useState<SmsErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  const submit = async () => {
    setSaved(false);
    const problems = templateProblems({ event, dltId, body });
    if (problems.length) return setErrors(problems);
    setBusy(true);
    const r = await answered(() => add({ event, language, dltId, body }));
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setDltId("");
    setBody("");
    setSaved(true);
    router.refresh();
  };

  const flip = async (tpl: SmsTemplate, next: boolean) => {
    setBusy(true);
    const r = await answered(() => toggle({ templateId: tpl.id, isActive: next }));
    setBusy(false);
    setListErrors(r.ok ? [] : r.errors);
    router.refresh();
  };

  return (
    <>
      <form
        className="sms-panel"
        aria-labelledby="sms-add-title"
        onSubmit={(e) => {
          e.preventDefault();
          void submit();
        }}
      >
        <h2 id="sms-add-title" className="sms-panel__title">
          {t("sms.templates.addTitle")}
        </h2>
        <p className="sms-muted">{t("sms.templates.addHint")}</p>
        <div className="sms-form">
          <Field label={t("sms.templates.event")}>
            <Select
              value={event}
              onChange={(e) => setEvent(e.target.value)}
              options={SMS_EVENTS.map((v) => ({ value: v, label: t(`sms.events.${v}`) }))}
            />
          </Field>
          <div className="sms-seg" role="group" aria-label={t("sms.templates.language")}>
            {(["en", "ml"] as const).map((l) => (
              <Button
                key={l}
                size="sm"
                variant={language === l ? "primary" : "secondary"}
                onClick={() => setLanguage(l)}
              >
                {t(`sms.languages.${l}`)}
              </Button>
            ))}
          </div>
          <Field label={t("sms.templates.dltId")} hint={t("sms.templates.dltIdHint")}>
            <Input inputMode="numeric" value={dltId} onChange={(e) => setDltId(e.target.value)} />
          </Field>
        </div>
        <Field
          label={t("sms.templates.body")}
          hint={t("sms.templates.bodyHint", { segments: segmentsOf(body.trim() || " ") })}
        >
          <textarea
            className="sms-textarea"
            rows={3}
            maxLength={640}
            value={body}
            onChange={(e) => setBody(e.target.value)}
          />
        </Field>
        <div>
          <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
            {t("sms.templates.add")}
          </ActionButton>
        </div>
        <SmsErrors errors={errors} />
        {saved ? (
          <p className="sms-ok" role="status">
            {t("sms.templates.added")}
          </p>
        ) : null}
      </form>

      <section className="sms-panel" aria-labelledby="sms-list-title">
        <h2 id="sms-list-title" className="sms-panel__title">
          {t("sms.templates.listTitle")}
        </h2>
        <SmsErrors errors={listErrors} />
        {templates.length === 0 ? (
          <p className="sms-muted">{t("sms.templates.empty")}</p>
        ) : (
          <ul className="sms-list">
            {templates.map((tpl) => (
              <li key={tpl.id} className="sms-row">
                <div className="sms-row__main">
                  <span className="sms-row__title">
                    {t(`sms.events.${tpl.event}`)} · {t(`sms.languages.${tpl.language}`)}
                  </span>
                  <span>{tpl.body}</span>
                  <span className="sms-muted">
                    {t("sms.templates.dltShown", {
                      id: tpl.dltId,
                      date: formats.date(tpl.createdAt),
                    })}
                  </span>
                </div>
                <div>
                  {tpl.isActive ? <Badge tone="brand">{t("sms.templates.inUse")}</Badge> : null}
                </div>
                <div className="sms-row__wide">
                  <Toggle
                    checked={tpl.isActive}
                    disabled={busy}
                    label={t("sms.templates.use")}
                    onChange={(next) => void flip(tpl, next)}
                  />
                </div>
              </li>
            ))}
          </ul>
        )}
      </section>
    </>
  );
}
