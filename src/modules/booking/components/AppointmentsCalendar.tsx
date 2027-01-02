"use client";
import { readOrSay } from "@/core/ui/no-connection";

import Link from "next/link";
import { useEffect, useState } from "react";
import { Button, Field, Select, SkeletonList } from "@/core/ui";
import { t } from "@/core/i18n";
import { addDays, type CalendarDay } from "../model";
import type { AppointmentPlace } from "../server/data";
import { loadCalendar } from "../server/actions";
import "./booking.css";
import { useFormats } from "@/core/regional/RegionalProvider";

const DAYS = 7;

/**
 * A branch's booked slots, a week at a time (Phase 3 section 9.2: "a calendar view per branch shows
 * booked slots"). Choose the branch and workspace, move a week back or forward. Each slot shows
 * booked of capacity and the jobs in it (only those the person may open).
 */
export function AppointmentsCalendar({
  places,
  today,
  timeZone,
}: {
  places: AppointmentPlace[];
  today: string;
  timeZone: string;
}) {
  const formats = useFormats();
  const [place, setPlace] = useState(
    places[0] ? `${places[0].branch_id}|${places[0].workspace_id}` : "",
  );
  const [from, setFrom] = useState(today);
  const query = `${place}|${from}`;
  const [answer, setAnswer] = useState<{ q: string; days: CalendarDay[] } | null>(null);
  // The last days stay on screen, dimmed, while the next ones load (section 25.6).
  const days = answer?.days ?? null;
  const loading = answer?.q !== query;

  useEffect(() => {
    const [branchId, workspaceId] = place.split("|");
    if (!branchId || !workspaceId) return;
    let live = true;
    void readOrSay(loadCalendar(branchId, workspaceId, from, DAYS)).then(
      (d) => live && d && setAnswer({ q: `${place}|${from}`, days: d }),
    );
    return () => {
      live = false;
    };
  }, [place, from]);

  if (!places.length) return <p className="bk-muted">{t("booking.calendar.none")}</p>;

  return (
    <div className="bk-cal">
      <div className="bk-grid">
        <Field id="bk-cal-place" label={t("booking.calendar.place")}>
          <Select
            id="bk-cal-place"
            value={place}
            onChange={(e) => setPlace(e.target.value)}
            options={places.map((p) => ({
              value: `${p.branch_id}|${p.workspace_id}`,
              label: `${p.branch_name} · ${p.workspace_name}`,
            }))}
          />
        </Field>
      </div>
      <div className="bk-row">
        <Button type="button" variant="secondary" onClick={() => setFrom(addDays(from, -DAYS))}>
          {t("booking.calendar.prev")}
        </Button>
        <Button type="button" variant="ghost" onClick={() => setFrom(today)}>
          {t("booking.calendar.today")}
        </Button>
        <Button type="button" variant="secondary" onClick={() => setFrom(addDays(from, DAYS))}>
          {t("booking.calendar.next")}
        </Button>
        <span className="bk-muted">{t("booking.calendar.zone", { zone: timeZone })}</span>
      </div>
      {days === null ? (
        <div role="status" aria-label={t("booking.calendar.loading")}>
          <SkeletonList rows={4} />
        </div>
      ) : (
        <div
          className="bk-cal__days hd-live"
          data-refreshing={loading || undefined}
          aria-busy={loading}
        >
          {days.map((d) => (
            <section key={d.day} className="bk-cal__day" aria-label={formats.weekday(d.day)}>
              <p className="bk-cal__dayname">{formats.weekday(d.day)}</p>
              {d.slots.every((s) => s.is_outside) ? (
                <p className="bk-muted">{t("booking.calendar.closed")}</p>
              ) : null}
              {d.slots.map((s) => (
                <div
                  key={s.starts_at}
                  className="bk-cal__slot"
                  data-full={s.booked >= s.capacity}
                  data-outside={s.is_outside || undefined}
                >
                  <div className="bk-cal__slothead">
                    <span>{formats.time(s.starts_at)}</span>
                    <span>
                      {s.is_outside
                        ? t("booking.calendar.outside")
                        : t("booking.calendar.booked", { booked: s.booked, capacity: s.capacity })}
                    </span>
                  </div>
                  {s.jobs.length ? (
                    <div className="bk-cal__jobs">
                      {s.jobs.map((j) => (
                        <Link key={j.id} href={`/jobs/${j.id}`}>
                          {j.job_number}
                        </Link>
                      ))}
                    </div>
                  ) : null}
                </div>
              ))}
            </section>
          ))}
        </div>
      )}
    </div>
  );
}
