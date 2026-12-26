import Link from "next/link";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";

/** Which part of a long list is shown, with the true total, and the way to the next part. */
export function Pages({
  page,
  size,
  total,
  formats: f,
  href,
  words,
}: {
  page: number;
  size: number;
  total: number;
  formats: Formats;
  href: (page: number) => string;
  words: { back: string; next: string };
}) {
  const from = (page - 1) * size + 1;
  if (total <= size || from > total) return null;
  const to = Math.min(page * size, total);
  return (
    <div className="match-pages">
      <span className="match-muted">
        {t("matching.result.showing", {
          from: f.count(from),
          to: f.count(to),
          total: f.count(total),
        })}
      </span>
      {page > 1 ? (
        <Link className="match-button" href={href(page - 1)}>
          {words.back}
        </Link>
      ) : null}
      {to < total ? (
        <Link className="match-button" href={href(page + 1)}>
          {words.next}
        </Link>
      ) : null}
    </div>
  );
}
