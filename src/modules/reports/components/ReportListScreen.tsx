"use client";

import Link from "next/link";
import { useMemo, useState } from "react";
import { Plus } from "lucide-react";
import { t } from "@/core/i18n";
import { Input, PageHeader } from "@/core/ui";
import { EmptyState } from "@/modules/campaign-reports/components/ReportParts";
import { Field } from "@/modules/customers/components/Field";
import {
  REPORT_GROUPS,
  reportAbout,
  reportHref,
  reportTitle,
  type OwnReport,
  type ReportList,
  type Words,
} from "../model";
import { MyFilesLink } from "./DownloadButton";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "./reports.css";

interface Item {
  id: string;
  href: string;
  title: string;
  about: string;
}

/** Every word typed is in the text, in any order. */
export const matches = (text: string, typed: string): boolean => {
  const within = text.toLocaleLowerCase();
  return typed
    .toLocaleLowerCase()
    .split(/\s+/)
    .every((word) => within.includes(word));
};

/**
 * The one Reports page: every report the person may open, by group, with a search, and the reports
 * they made themselves. A later milestone adds a report to the database list and its words to
 * reports.json; nothing changes here.
 */
export function ReportListScreen({
  list,
  own,
  canMake,
  words,
}: {
  list: ReportList;
  own: OwnReport[];
  canMake: boolean;
  words: Words;
}) {
  const [typed, setTyped] = useState("");
  const groups = useMemo(() => {
    const mine: Item[] = own.map((r) => ({
      id: r.id,
      href: `/reports/own/${r.id}`,
      title: r.name,
      about: [
        t(`reports.own.bases.${r.base}`, { ...words }),
        r.is_mine || !r.made_by ? "" : t("reports.own.by", { name: r.made_by }),
      ]
        .filter(Boolean)
        .join(" · "),
    }));
    // A group this version has no name for still shows, last.
    const known = new Set<string>(REPORT_GROUPS);
    const names = [
      ...REPORT_GROUPS,
      ...new Set(list.reports.map((r) => r.group).filter((g) => !known.has(g))),
    ];
    return [
      { id: "own", title: t("reports.own.title"), items: mine },
      ...names.map((g) => ({
        id: g,
        title: t(`reports.groups.${g}`, { ...words }),
        items: list.reports
          .filter((r) => r.group === g)
          .map((r) => ({
            id: r.key,
            href: reportHref(r.key),
            title: reportTitle(r.key, words),
            about: reportAbout(r.key, words),
          })),
      })),
    ];
  }, [list, own, words]);
  const typedWords = typed.trim();
  // Names first: the line below a name is searched only when no name has the words.
  const named = groups.some((g) => g.items.some((i) => matches(i.title, typedWords)));
  const shown = groups
    .map((g) => ({
      ...g,
      items: g.items.filter((i) => matches(named ? i.title : `${i.title} ${i.about}`, typedWords)),
    }))
    .filter((g) => g.items.length > 0);

  return (
    <div className="app-stack cr rp">
      <PageHeader
        title={t("reports.title")}
        actions={
          <>
            {list.can_export ? <MyFilesLink /> : null}
            {canMake ? (
              <Link className="hd-btn hd-btn--secondary" href="/reports/own/new">
                <Plus size={16} aria-hidden="true" />
                {t("reports.own.make")}
              </Link>
            ) : null}
          </>
        }
      />
      <p className="cr-muted">{t("reports.intro")}</p>
      <div className="rp-search">
        <Field label={t("reports.search")} hint={t("reports.searchHint")}>
          <Input
            type="search"
            value={typed}
            maxLength={60}
            onChange={(e) => setTyped(e.target.value)}
          />
        </Field>
      </div>
      {shown.length === 0 ? <EmptyState>{t("reports.noMatch")}</EmptyState> : null}
      {shown.map((g) => (
        <section key={g.id} className="rp-group" aria-labelledby={`rp-g-${g.id}`}>
          <h2 id={`rp-g-${g.id}`} className="rp-group__title">
            {g.title}
          </h2>
          <ul className="rp-list">
            {g.items.map((i) => (
              <li key={i.id}>
                <Link className="rp-item" href={i.href}>
                  <strong>{i.title}</strong>
                  <span>{i.about}</span>
                </Link>
              </li>
            ))}
          </ul>
        </section>
      ))}
    </div>
  );
}
