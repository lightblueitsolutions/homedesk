"use client";
import { useEffect, useRef, useState } from "react";
import { Dialog, Icon, toast } from "@/core/ui";
import { SkeletonText } from "@/core/ui/skeleton";
import { useLater } from "@/core/ui/use-later";
import { t } from "@/core/i18n";
import { announceSoftRefresh } from "@/core/shell/soft-refresh";
import type { TopQuickButton } from "../top-quick";
import type { QuickEntrySubmit } from "./QuickEntryDialog";
import { QuickIcon } from "./QuickIcon";
import "./top-quick.css";

const loadDialog = () => import("./QuickEntryDialog");

/**
 * Quick Entry buttons (for example "Emergency Visit") in the top bar of every page (Ibrahim,
 * 19 Dec 2026, DL-5100). The server passes only the buttons this person may use: they may make
 * first entries, and the button is switched on in one of their branches that offers its
 * workspace. Wide screens show each button with its name; narrower screens show the coloured
 * icon; on a phone with more than two buttons one Quick Entry button opens the list.
 */
export function TopQuickEntry({
  buttons,
  countryCode,
  submit,
}: {
  buttons: TopQuickButton[];
  countryCode: string;
  submit: QuickEntrySubmit;
}) {
  const [active, setActive] = useState<TopQuickButton | null>(null);
  const [menuOpen, setMenuOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const { part: dialog, failed } = useLater(loadDialog, active !== null);

  useEffect(() => {
    if (!menuOpen) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setMenuOpen(false);
    const onClick = (e: MouseEvent) => {
      if (box.current && !box.current.contains(e.target as Node)) setMenuOpen(false);
    };
    document.addEventListener("keydown", onKey);
    document.addEventListener("mousedown", onClick);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("mousedown", onClick);
    };
  }, [menuOpen]);

  if (!buttons.length) return null;
  const many = buttons.length > 2;
  const name = (b: TopQuickButton) =>
    t("jobs.quick.topButton", { label: b.label, workspace: b.workspaceName });
  const pick = (b: TopQuickButton) => {
    setMenuOpen(false);
    setActive(b);
  };

  return (
    <div className="app-topquick" ref={box} data-many={many ? "true" : undefined}>
      <div className="app-topquick__row" role="group" aria-label={t("jobs.quick.title")}>
        {buttons.map((b) => (
          <button
            key={b.id}
            type="button"
            className="app-topquick__btn hd-focusable"
            data-colour={b.colour}
            aria-label={name(b)}
            title={name(b)}
            onClick={() => pick(b)}
          >
            <QuickIcon name={b.icon} />
            <span className="app-topquick__label">{b.label}</span>
          </button>
        ))}
      </div>
      {many ? (
        <button
          type="button"
          className="app-topquick__more hd-focusable"
          data-colour={buttons[0]!.colour}
          aria-label={t("jobs.quick.title")}
          aria-expanded={menuOpen}
          aria-haspopup="true"
          onClick={() => setMenuOpen((v) => !v)}
        >
          <Icon name="bolt" size={18} />
          <span className="app-topquick__more-label">{t("jobs.quick.title")}</span>
        </button>
      ) : null}
      {menuOpen ? (
        <div className="app-topquick__menu" role="group" aria-label={t("jobs.quick.title")}>
          {buttons.map((b) => (
            <button
              key={b.id}
              type="button"
              className="app-topquick__item hd-focusable"
              data-colour={b.colour}
              onClick={() => pick(b)}
            >
              <QuickIcon name={b.icon} />
              <span className="app-topquick__item-label">{b.label}</span>
              <span className="app-topquick__item-ws">{b.workspaceName}</span>
            </button>
          ))}
        </div>
      ) : null}
      {active && !dialog ? (
        <Dialog open title={active.label} onClose={() => setActive(null)}>
          {failed ? (
            <p role="alert">{t("core.errors.noConnection")}</p>
          ) : (
            <SkeletonText lines={3} />
          )}
        </Dialog>
      ) : null}
      {active && dialog ? (
        <dialog.QuickEntryDialog
          button={active}
          branchId={active.branches.length === 1 ? active.branches[0]!.id : undefined}
          branches={active.branches}
          countryCode={countryCode}
          submit={submit}
          onClose={() => setActive(null)}
          onDone={(number) => {
            setActive(null);
            toast.success(t("jobs.quick.added", { number }));
            // Boards, counts and the bell read again, so the new job shows without a reload.
            announceSoftRefresh();
          }}
        />
      ) : null}
    </div>
  );
}
