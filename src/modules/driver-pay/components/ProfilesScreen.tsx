"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { Badge, Button, Icon, PageHeader, SavedSignal, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  draftFromProfile,
  emptyProfile,
  ruleText,
  type DriverPayResult,
  type ProfileDraft,
  type ProfilesData,
} from "../model";
import { ProfileEditor, type ProfileEditorActions } from "./ProfileEditor";
import { DriverPayErrors, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface ProfilesActions extends ProfileEditorActions {
  setActive: WithKey<
    (input: {
      profileId: string;
      isActive: boolean;
    }) => Promise<DriverPayResult<{ profile_id: string }>>
  >;
  assign: WithKey<
    (input: {
      profileId: string;
      driverId: string;
      kind: "staff" | "external";
      on: boolean;
    }) => Promise<DriverPayResult<{ profile_id: string }>>
  >;
}

/**
 * Payment profiles (Phase 2 section 8.1): the Owner lists, creates, edits and pauses profiles; the
 * Owner and branch managers give drivers a profile from a toggle list (one profile per driver, so
 * turning a driver on here moves them off their old profile).
 */
export function ProfilesScreen({
  data,
  currency,
  actions,
}: {
  data: ProfilesData | null;
  currency: string;
  actions: ProfilesActions;
}) {
  const formats = useFormats();
  const [draft, setDraft] = useState<ProfileDraft | null>(null);
  const [saved, setSaved] = useState(false);
  const [assignFor, setAssignFor] = useState<string | null>(null);
  const { busy, errors, run } = useAction();

  if (!data) {
    return (
      <div className="app-stack earn-screen">
        <PageHeader title={t("driverPay.profiles.title")} breadcrumbs={[t("earnings.nav.group")]} />
        <p className="earn-muted">{t("driverPay.profiles.notAllowed")}</p>
      </div>
    );
  }

  if (draft) {
    return (
      <ProfileEditor
        initial={draft}
        currency={currency}
        actions={actions}
        onClose={(didSave) => {
          setDraft(null);
          setSaved(didSave);
        }}
      />
    );
  }

  const money = (n: number) => formats.money(n, currency);
  const profileName = (id: string | null) => data.profiles.find((p) => p.id === id)?.name ?? null;

  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={t("driverPay.profiles.title")}
        meta={<span className="earn-muted">{t("driverPay.profiles.subtitle")}</span>}
        breadcrumbs={[t("earnings.nav.group")]}
        actions={
          data.can_manage ? (
            <Button
              variant="primary"
              icon={<Icon name="plus" size={16} />}
              onClick={() => {
                setSaved(false);
                setDraft(emptyProfile());
              }}
            >
              {t("driverPay.profiles.new")}
            </Button>
          ) : undefined
        }
      />
      <SavedSignal show={saved} />
      <DriverPayErrors errors={errors} />

      {data.profiles.length ? (
        <ul className="earn-list">
          {data.profiles.map((p) => {
            const drivers = data.drivers.filter((x) => x.profile_id === p.id);
            const open = assignFor === p.id;
            return (
              <li key={p.id} className="earn-rule earn-rule--stack">
                <div className="earn-rule__row">
                  <div className="earn-rule__body">
                    {data.can_manage ? (
                      <button
                        type="button"
                        className="earn-rule__open hd-focusable"
                        onClick={() => {
                          setSaved(false);
                          setDraft(draftFromProfile(p));
                        }}
                      >
                        {p.name}
                      </button>
                    ) : (
                      <span className="earn-strong">{p.name}</span>
                    )}
                    <span className="earn-muted">
                      {p.rules.map((r) => ruleText(r, money)).join(" + ")}
                    </span>
                    <div className="earn-item__meta">
                      {p.is_active ? (
                        <Badge tone="brand" glyph={<Icon name="check" size={12} />}>
                          {t("driverPay.profiles.active")}
                        </Badge>
                      ) : (
                        <Badge tone="neutral" glyph={<Icon name="clock" size={12} />}>
                          {t("driverPay.profiles.paused")}
                        </Badge>
                      )}
                      {p.is_full_time ? (
                        <Badge tone="neutral" dot={false}>
                          {t("driverPay.line.fullTime")}
                        </Badge>
                      ) : null}
                      {p.is_tips_pass_through ? (
                        <Badge tone="neutral" dot={false}>
                          {t("driverPay.profiles.tipsOn")}
                        </Badge>
                      ) : null}
                      <span className="earn-muted">
                        {t("driverPay.profiles.counts", {
                          drivers: p.driver_count,
                          lines: p.line_count,
                        })}
                      </span>
                    </div>
                  </div>
                  {data.can_manage ? (
                    <Toggle
                      checked={p.is_active}
                      disabled={busy}
                      ariaLabel={t("driverPay.profiles.toggleLabel", { name: p.name })}
                      onChange={(next) =>
                        void run(() =>
                          keyedAnswer(
                            actions.setActive,
                            "ProfilesScreen.setActive",
                          )({ profileId: p.id, isActive: next }),
                        )
                      }
                    />
                  ) : null}
                </div>
                <div>
                  <Button
                    variant="secondary"
                    size="sm"
                    aria-expanded={open}
                    onClick={() => setAssignFor(open ? null : p.id)}
                  >
                    {open
                      ? t("driverPay.profiles.hideDrivers")
                      : t("driverPay.profiles.assign", { count: drivers.length })}
                  </Button>
                </div>
                {open ? (
                  data.drivers.length ? (
                    <div className="earn-group">
                      <p className="earn-muted">{t("driverPay.profiles.assignHint")}</p>
                      <ToggleList
                        items={data.drivers.map((x) => {
                          const other =
                            x.profile_id && x.profile_id !== p.id
                              ? profileName(x.profile_id)
                              : null;
                          return {
                            id: `${x.kind}:${x.id}`,
                            label: x.name,
                            hint: [
                              x.kind === "external"
                                ? t("driverPay.line.external")
                                : t("driverPay.profiles.staffDriver"),
                              x.detail,
                              other ? t("driverPay.profiles.onOther", { name: other }) : null,
                            ]
                              .filter(Boolean)
                              .join(" · "),
                            checked: x.profile_id === p.id,
                            disabled: busy || (!p.is_active && x.profile_id !== p.id),
                          };
                        })}
                        onChange={(key, on) => {
                          const [kind, driverId] = key.split(":") as ["staff" | "external", string];
                          void run(() =>
                            keyedAnswer(
                              actions.assign,
                              "ProfilesScreen.assign",
                            )({ profileId: p.id, driverId, kind, on }),
                          );
                        }}
                      />
                    </div>
                  ) : (
                    <p className="earn-muted">{t("driverPay.profiles.noDrivers")}</p>
                  )
                ) : null}
              </li>
            );
          })}
        </ul>
      ) : (
        <p className="earn-muted">{t("driverPay.profiles.empty")}</p>
      )}
    </div>
  );
}
