"use client";

import { useEffect, useId, useRef, useState, type CSSProperties } from "react";
import { LifeBuoy, Mail, Phone } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";

export interface HelpContact {
  name: string;
  email: string;
  /** International form, e.g. +919876543210. */
  phone: string;
}

/**
 * The help menu in the top bar (standard v4.1 §2.3): the company's own support contact, with
 * tap-to-email and tap-to-call. Before the Owner gives one, it says so, and the Owner gets a link to
 * company settings. Closes on Escape, on a second tap and on a tap outside.
 */
export function HelpMenu({
  contact,
  settingsHref,
}: {
  contact: HelpContact | null;
  /** Only for the Owner, who can add the contact. */
  settingsHref?: string;
}) {
  const [open, setOpen] = useState(false);
  // On phones the panel is fixed below the top bar: measured from the button, so a banner above
  // the bar never makes it overlap (review S4).
  const [top, setTop] = useState<number | null>(null);
  const box = useRef<HTMLSpanElement>(null);
  const panelId = useId();

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setOpen(false);
    };
    const onDown = (e: PointerEvent) => {
      if (box.current && !box.current.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener("keydown", onKey);
    document.addEventListener("pointerdown", onDown);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("pointerdown", onDown);
    };
  }, [open]);

  return (
    <span className="app-help" ref={box}>
      <Button
        variant="ghost"
        title={t("shell.help.button")}
        aria-expanded={open}
        aria-controls={open ? panelId : undefined}
        icon={<LifeBuoy size={18} />}
        onClick={() => {
          const r = box.current?.getBoundingClientRect();
          setTop(r ? Math.round(r.bottom + 6) : null);
          setOpen((o) => !o);
        }}
      />
      {open ? (
        <div
          id={panelId}
          className="app-help__panel"
          role="region"
          aria-label={t("shell.help.title")}
          style={top === null ? undefined : ({ "--help-panel-top": `${top}px` } as CSSProperties)}
        >
          <p className="app-help__title">{t("shell.help.title")}</p>
          {contact ? (
            <>
              <p className="app-help__name">{contact.name}</p>
              <a className="app-help__row" href={`mailto:${contact.email}`}>
                <Mail size={16} aria-hidden="true" />
                <span>{contact.email}</span>
              </a>
              <a className="app-help__row" href={`tel:${contact.phone}`}>
                <Phone size={16} aria-hidden="true" />
                <span>{contact.phone}</span>
              </a>
            </>
          ) : (
            <>
              <p className="app-help__none">{t("shell.help.none")}</p>
              {settingsHref ? (
                <a className="app-help__row" href={settingsHref}>
                  {t("shell.help.ownerAdd")}
                </a>
              ) : null}
            </>
          )}
        </div>
      ) : null}
    </span>
  );
}
