"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { ActionButton, Badge, Button, Dialog, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { readOrSay } from "@/core/ui/no-connection";
import { HeldFields } from "@/core/ui/held-fields";
import { useChoice } from "@/core/ui/use-choice";
import { Field } from "@/modules/customers/components/Field";
import { whatsappUrl } from "@/modules/field/model";
import {
  daysSince,
  parseAmount,
  type MoneyResult,
  type PayLaterCustomer,
  type PayLaterList,
  type PayLaterReminder,
  type PayLaterSettings,
} from "../model";
import { AmountField } from "./MoneyFields";
import { MoneyErrors, MoneyLine, MoneySection, newKey, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";
import { displayPhone } from "@/core/phone";

type Done = MoneyResult<unknown>;

export interface PayLaterActions {
  setLimit: (input: { customerId: string; limit: string }) => Promise<Done>;
  settle: (input: {
    customerId: string;
    branchId: string;
    modeId: string;
    amount: string;
    reference: string | null;
    collectedByStaffId: string | null;
    requestKey: string;
  }) => Promise<Done>;
  writeOff: (input: {
    customerId: string;
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<Done>;
  remind: (customerId: string) => Promise<MoneyResult<PayLaterReminder>>;
}

/** "12 days ago", "Today", or "Never" for a moment, by the server's clock. */
function ago(iso: string | null, nowMs: number, never = t("money.payLater.never")): string {
  const d = daysSince(iso, nowMs);
  if (d === null) return never;
  return d === 0 ? t("money.payLater.today") : t("money.payLater.daysAgo", { days: d });
}

// ---------------------------------------------------------------- the Pay-later list (section 7.3)

/**
 * The Pay-later list: who owes what, oldest unpaid first, with the limit and the last reminder.
 * A row opens the customer, where the balance is settled, written off or reminded.
 */
export function PayLaterListScreen({
  initial,
  currency,
  serverNow,
  showSettings,
  load,
  remind,
  payOff,
}: {
  initial: PayLaterList;
  currency: string;
  serverNow: string;
  showSettings: boolean;
  load: (input: { search: string | null; owingOnly: boolean }) => Promise<PayLaterList | null>;
  remind: PayLaterActions["remind"];
  /** For a person who may take payments (P2-080): read the customer, then the same settlement as
   * on the customer's page. Absent, the list has no Record settlement. */
  payOff?: {
    open: (customerId: string) => Promise<PayLaterCustomer | null>;
    settle: PayLaterActions["settle"];
  };
}) {
  const formats = useFormats();
  const [list, setList] = useState(initial);
  const [search, setSearch] = useState("");
  // What the list was asked for; the box above it may hold a text that is still being typed.
  const { choice, now: asked, read } = useChoice({ search: "", owingOnly: true });
  const { owingOnly } = choice;
  const [busy, setBusy] = useState(false);
  const [reminding, setReminding] = useState<string | null>(null);
  const [opening, setOpening] = useState<string | null>(null);
  const [settling, setSettling] = useState<PayLaterCustomer | null>(null);
  const [refused, setRefused] = useState(false);
  const money = (n: number) => formats.money(n, currency);
  const now = Date.parse(serverNow);

  const startPayOff = async (customerId: string) => {
    if (!payOff || opening) return;
    setOpening(customerId);
    setRefused(false);
    let isLost = false;
    const customer = await readOrSay(
      payOff.open(customerId).catch((failure: unknown) => {
        isLost = true;
        throw failure;
      }),
    );
    setOpening(null);
    if (customer?.can.settle) setSettling(customer);
    else setRefused(!isLost);
  };

  const reload = async (nextSearch: string, nextOwing: boolean) => {
    setBusy(true);
    const next = await read({ search: nextSearch, owingOnly: nextOwing }, () =>
      load({ search: nextSearch || null, owingOnly: nextOwing }),
    );
    if (next) setList(next);
    setBusy(false);
  };

  return (
    <div className="app-stack money-screen" aria-busy={busy}>
      <PageHeader
        title={t("money.payLater.listTitle")}
        breadcrumbs={[t("money.nav.group")]}
        actions={
          showSettings ? (
            <Link className="money-link" href="/money/pay-later/settings">
              {t("money.payLater.settingsTitle")}
            </Link>
          ) : null
        }
      />
      <p className="money-muted">{t("money.payLater.listHelp")}</p>
      {!list.is_on ? <p className="money-note money-note--bad">{t("money.payLater.off")}</p> : null}
      <div className="money-totals">
        <MoneyLine label={t("money.payLater.totalOwed")} value={money(list.total_owed)} strong />
        <MoneyLine
          label={t("money.payLater.customersOwing")}
          value={String(list.customers_owing)}
        />
      </div>
      <form
        className="money-filters"
        onSubmit={(e) => {
          e.preventDefault();
          void reload(search, owingOnly);
        }}
      >
        <Field label={t("money.payLater.search")}>
          <Input
            type="search"
            value={search}
            maxLength={60}
            onChange={(e) => setSearch(e.target.value)}
            onBlur={() => void reload(search, owingOnly)}
          />
        </Field>
        <Toggle
          checked={!owingOnly}
          label={t("money.payLater.showAll")}
          onChange={(v) => void reload(search, !v)}
        />
      </form>
      {refused ? <MoneyErrors errors={["not_allowed"]} /> : null}
      {list.rows.length === 0 ? (
        <p className="money-muted">
          {search ? t("money.payLater.noMatch") : t("money.payLater.nobodyOwes")}
        </p>
      ) : (
        <ul className="money-pl-list">
          {list.rows.map((r) => (
            <li key={r.customer_id} className="money-pl-row">
              <div className="money-pl-row__who">
                <Link href={`/customers/${r.customer_id}`}>{r.name ?? "—"}</Link>
                {r.mobile ? (
                  <span className="money-muted money-mono">{displayPhone(r.mobile)}</span>
                ) : null}
                <span className="money-muted">
                  {t("money.payLater.rowDates", {
                    oldest: ago(r.oldest_unpaid_at, now, "—"),
                    reminder: ago(r.last_reminder_at, now),
                  })}
                </span>
              </div>
              <div className="money-pl-row__amount">
                <p className="money-big money-mono">{money(r.balance)}</p>
                <p className="money-muted">
                  {t("money.payLater.limit")} <span className="money-mono">{money(r.limit)}</span>
                  {r.has_own_limit ? "" : ` (${t("money.payLater.companyDefault")})`}
                </p>
                <div className="money-actions">
                  {r.balance > 0 && payOff ? (
                    <Button
                      variant="secondary"
                      disabled={opening !== null}
                      onClick={() => void startPayOff(r.customer_id)}
                    >
                      {t("money.payLater.settle")}
                    </Button>
                  ) : null}
                  {r.balance > 0 && r.mobile ? (
                    <Button variant="secondary" onClick={() => setReminding(r.customer_id)}>
                      {t("money.payLater.remind")}
                    </Button>
                  ) : null}
                </div>
              </div>
            </li>
          ))}
        </ul>
      )}
      {settling && payOff ? (
        <SettleDialog
          data={settling}
          money={money}
          customerName={list.rows.find((r) => r.customer_id === settling.customer_id)?.name ?? null}
          onClose={() => {
            setSettling(null);
            void reload(search, owingOnly);
          }}
          reRead={() => void reload(asked().search, asked().owingOnly)}
          action={payOff.settle}
        />
      ) : null}
      {reminding ? (
        <ReminderDialog
          customerId={reminding}
          action={remind}
          onClose={() => {
            setReminding(null);
            void reload(search, owingOnly);
          }}
        />
      ) : null}
    </div>
  );
}

// ---------------------------------------------------------------- the card on Customer 360

type CardOpen = null | "limit" | "settle" | "writeOff" | "remind";

/** The Pay Later card of Customer 360 (section 7.3): balance, limit, history and what may be done. */
export function PayLaterCard({
  data,
  currency,
  serverNow,
  actions,
}: {
  data: PayLaterCustomer;
  currency: string;
  serverNow: string;
  actions: PayLaterActions;
}) {
  const formats = useFormats();
  const [open, setOpen] = useState<CardOpen>(null);
  const money = (n: number) => formats.money(n, currency);
  const now = Date.parse(serverNow);
  const close = () => setOpen(null);
  const { can } = data;

  return (
    <section className="money-panel" aria-labelledby="money-pl-title">
      <div className="money-section__head">
        <h2 id="money-pl-title" className="money-section__title">
          {t("money.payLater.title")}
        </h2>
        <div className="money-actions">
          {can.settle ? (
            <Button variant="primary" onClick={() => setOpen("settle")}>
              {t("money.payLater.settle")}
            </Button>
          ) : null}
          {can.remind ? (
            <Button variant="secondary" onClick={() => setOpen("remind")}>
              {t("money.payLater.remind")}
            </Button>
          ) : null}
          {can.set_limit ? (
            <Button variant="secondary" onClick={() => setOpen("limit")}>
              {t("money.payLater.setLimit")}
            </Button>
          ) : null}
          {can.write_off ? (
            <Button variant="danger" onClick={() => setOpen("writeOff")}>
              {t("money.payLater.writeOff")}
            </Button>
          ) : null}
        </div>
      </div>
      {!data.is_on ? <p className="money-note money-note--bad">{t("money.payLater.off")}</p> : null}
      {!data.is_active_customer ? (
        <p className="money-muted">{t("money.payLater.inactiveCustomer")}</p>
      ) : null}
      <div className="money-paylater">
        <dl className="money-paylater__facts">
          <div>
            <dt>{t("money.payLater.owes")}</dt>
            <dd className="money-big money-mono">{money(data.balance)}</dd>
          </div>
          <div>
            <dt>
              {t("money.payLater.limit")}
              {data.own_limit === null ? ` (${t("money.payLater.companyDefault")})` : ""}
            </dt>
            <dd className="money-mono money-strong">{money(data.limit)}</dd>
          </div>
          <div>
            <dt>{t("money.payLater.available")}</dt>
            <dd className="money-mono money-strong">{money(data.available)}</dd>
          </div>
          <div>
            <dt>{t("money.payLater.oldestUnpaid")}</dt>
            <dd>{ago(data.oldest_unpaid_at, now, "—")}</dd>
          </div>
          <div>
            <dt>{t("money.payLater.lastReminder")}</dt>
            <dd>
              {data.last_reminder_at
                ? t("money.payLater.reminderBy", {
                    when: formats.dateTime(data.last_reminder_at),
                    name: data.last_reminder_by ?? "—",
                  })
                : t("money.payLater.never")}
            </dd>
          </div>
        </dl>
      </div>
      <MoneySection title={t("money.payLater.history")}>
        {data.entries.length === 0 ? (
          <p className="money-muted">{t("money.payLater.noHistory")}</p>
        ) : (
          <ul className="money-pl-entries">
            {data.entries.map((e) => (
              <li key={e.id}>
                <span className="money-pl-row__who">
                  <span className="money-strong">
                    {t(`money.payLater.entry.${e.kind}`)}
                    {e.job_number ? ` · ${e.job_number}` : ""}
                    {e.mode_name && e.kind === "settlement" ? ` · ${e.mode_name}` : ""}{" "}
                    {e.is_over_limit ? (
                      <Badge tone="warn">{t("money.payLater.overLimitTag")}</Badge>
                    ) : null}
                  </span>
                  <span className="money-muted">
                    {formats.dateTime(e.created_at)}
                    {e.created_by_name ? ` · ${e.created_by_name}` : ""}
                    {e.branch_name ? ` · ${e.branch_name}` : ""}
                  </span>
                  {e.reason || e.override_reason ? (
                    <span className="money-muted">{e.override_reason ?? e.reason}</span>
                  ) : null}
                </span>
                <span className="money-mono money-strong">
                  {e.signed_amount > 0 ? "+" : "−"}
                  {money(Math.abs(e.signed_amount))}
                </span>
              </li>
            ))}
          </ul>
        )}
      </MoneySection>
      {open === "limit" ? (
        <LimitDialog data={data} money={money} onClose={close} action={actions.setLimit} />
      ) : null}
      {open === "settle" ? (
        <SettleDialog data={data} money={money} onClose={close} action={actions.settle} />
      ) : null}
      {open === "writeOff" ? (
        <WriteOffDialog data={data} money={money} onClose={close} action={actions.writeOff} />
      ) : null}
      {open === "remind" ? (
        <ReminderDialog customerId={data.customer_id} action={actions.remind} onClose={close} />
      ) : null}
    </section>
  );
}

function DialogFooter({
  busy,
  onClose,
  label,
  form,
}: {
  busy: boolean;
  onClose: () => void;
  label: string;
  form: string;
}) {
  return (
    <div className="money-actions money-actions--end">
      <Button variant="ghost" onClick={onClose} disabled={busy}>
        {t("money.common.back")}
      </Button>
      <ActionButton type="submit" form={form} variant="primary" busy={busy} doneLabel={false}>
        {label}
      </ActionButton>
    </div>
  );
}

function LimitDialog({
  data,
  money,
  onClose,
  action,
}: {
  data: PayLaterCustomer;
  money: (n: number) => string;
  onClose: () => void;
  action: PayLaterActions["setLimit"];
}) {
  const [limit, setLimit] = useState(data.own_limit === null ? "" : String(data.own_limit));
  const { busy, errors, run } = useAction();
  const raw = limit.trim();
  const bad = raw !== "" && !/^0+(\.0{1,2})?$/.test(raw) && !parseAmount(raw);
  return (
    <Dialog
      open
      title={t("money.payLater.setLimit")}
      description={t("money.payLater.setLimitHelp", { amount: money(data.default_limit) })}
      onClose={onClose}
      footer={
        <DialogFooter
          busy={busy}
          onClose={onClose}
          label={t("money.common.save")}
          form="money-pl-limit-form"
        />
      }
    >
      <form
        id="money-pl-limit-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() => action({ customerId: data.customer_id, limit })).then(
            (r) => r !== null && onClose(),
          );
        }}
      >
        <MoneyErrors errors={errors} />
        <Field
          label={t("money.payLater.ownLimit")}
          error={bad ? t("money.errors.amount_invalid") : undefined}
        >
          <Input
            value={limit}
            inputMode="decimal"
            mono
            maxLength={13}
            invalid={bad}
            onChange={(e) => setLimit(e.target.value.replace(/[^0-9.,]/g, ""))}
            autoComplete="off"
          />
        </Field>
      </form>
    </Dialog>
  );
}

function SettleDialog({
  data,
  money,
  customerName,
  onClose,
  reRead,
  action,
}: {
  data: PayLaterCustomer;
  money: (n: number) => string;
  /** Named when the window opens from a list of customers. */
  customerName?: string | null;
  onClose: () => void;
  /** Where the page keeps its own copy of the list: how to read it again. */
  reRead?: () => void;
  action: PayLaterActions["settle"];
}) {
  const [key] = useState(newKey);
  const [branchId, setBranchId] = useState(data.branches[0]?.id ?? "");
  const cash = data.modes.find((m) => m.is_cash_like) ?? data.modes[0];
  const [modeId, setModeId] = useState(cash?.id ?? "");
  const [amount, setAmount] = useState(String(data.balance));
  const [reference, setReference] = useState("");
  const [collector, setCollector] = useState("me");
  const { busy, errors, run, held } = useAction(true, reRead);
  const collectors = [
    { value: "me", label: t("money.pay.meDesk") },
    ...data.collectors
      .filter((c) => c.branch_id === branchId)
      .map((c) => ({ value: c.staff_id, label: c.name })),
  ];
  return (
    <Dialog
      open
      title={t("money.payLater.settle")}
      description={
        customerName
          ? t("money.payLater.settleHelpNamed", {
              name: customerName,
              amount: money(data.balance),
            })
          : t("money.payLater.settleHelp", { amount: money(data.balance) })
      }
      onClose={onClose}
      footer={
        <DialogFooter
          busy={busy}
          onClose={onClose}
          label={t("money.pay.save")}
          form="money-pl-settle-form"
        />
      }
    >
      <form
        id="money-pl-settle-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({
              customerId: data.customer_id,
              branchId,
              modeId,
              amount,
              reference: reference || null,
              collectedByStaffId: collector === "me" ? null : collector,
              requestKey: key,
            }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          {data.branches.length > 1 ? (
            <Field label={t("money.payLater.settleBranch")} required>
              <Select
                value={branchId}
                onChange={(e) => {
                  setBranchId(e.target.value);
                  setCollector("me");
                }}
                options={data.branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          ) : null}
          <Field label={t("money.pay.mode")} required>
            <Select
              value={modeId}
              onChange={(e) => setModeId(e.target.value)}
              options={data.modes.map((m) => ({ value: m.id, label: m.name }))}
            />
          </Field>
          <AmountField value={amount} onChange={setAmount} />
          <Field label={t("money.pay.collectedBy")}>
            <Select
              value={collector}
              onChange={(e) => setCollector(e.target.value)}
              options={collectors}
            />
          </Field>
          <Field label={t("money.pay.reference")} hint={t("money.pay.referenceHint")}>
            <Input
              value={reference}
              maxLength={80}
              onChange={(e) => setReference(e.target.value)}
              autoComplete="off"
            />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}

function WriteOffDialog({
  data,
  money,
  onClose,
  action,
}: {
  data: PayLaterCustomer;
  money: (n: number) => string;
  onClose: () => void;
  action: PayLaterActions["writeOff"];
}) {
  const [key] = useState(newKey);
  const [amount, setAmount] = useState(String(data.balance));
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction();
  return (
    <Dialog
      open
      title={t("money.payLater.writeOff")}
      description={t("money.payLater.writeOffHelp", { amount: money(data.balance) })}
      onClose={onClose}
      footer={
        <DialogFooter
          busy={busy}
          onClose={onClose}
          label={t("money.payLater.writeOff")}
          form="money-pl-writeoff-form"
        />
      }
    >
      <form
        id="money-pl-writeoff-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({ customerId: data.customer_id, amount, reason, requestKey: key }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          <AmountField value={amount} onChange={setAmount} />
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}

/**
 * The reminder (section 7.3): the workspace's Pay Later reminder template filled in (or a plain
 * fallback), shown first; "Open WhatsApp" then opens a chat. HomeDesk sends nothing itself.
 */
function ReminderDialog({
  customerId,
  action,
  onClose,
}: {
  customerId: string;
  action: PayLaterActions["remind"];
  onClose: () => void;
}) {
  const [reminder, setReminder] = useState<PayLaterReminder | null>(null);
  const [text, setText] = useState("");
  const { busy, errors, run } = useAction(false);
  // Opening the dialog asks the server once for the filled message (it also notes the reminder).
  const asked = useRef(false);
  useEffect(() => {
    if (asked.current) return;
    asked.current = true;
    void run(() => action(customerId)).then((r) => {
      if (!r) return;
      setReminder(r);
      setText(
        r.text ??
          t("money.payLater.reminderFallback", {
            name: r.customer_name,
            trade: r.trade_name,
            amount: r.amount,
          }),
      );
    });
  }, [action, customerId, run]);
  const url = reminder ? whatsappUrl(reminder.number, text) : null;
  return (
    <Dialog
      open
      title={t("money.payLater.reminderTitle")}
      description={t("money.payLater.reminderHelp")}
      onClose={onClose}
      footer={
        <div className="money-actions money-actions--end">
          <Button variant="ghost" onClick={onClose}>
            {t("money.common.back")}
          </Button>
          {url ? (
            <a
              className="money-submit"
              href={url}
              target="_blank"
              rel="noopener noreferrer"
              onClick={onClose}
            >
              {t("money.payLater.openWhatsApp")}
            </a>
          ) : null}
        </div>
      }
    >
      <div className="money-form" aria-busy={busy}>
        <MoneyErrors errors={errors} />
        {busy && !reminder ? <p className="money-muted">{t("money.common.loading")}</p> : null}
        {reminder ? (
          <>
            {reminder.empty.length ? (
              <p className="money-note money-note--bad">
                {t("money.payLater.reminderEmpty", { parts: reminder.empty.join(", ") })}
              </p>
            ) : null}
            <Field label={t("money.payLater.reminderTitle")}>
              <textarea
                className="money-textarea"
                value={text}
                rows={5}
                maxLength={1000}
                onChange={(e) => setText(e.target.value)}
              />
            </Field>
          </>
        ) : null}
      </div>
    </Dialog>
  );
}

// ---------------------------------------------------------------- the Owner's settings (section 7.1)

export function PayLaterSettingsScreen({
  initial,
  currency,
  save,
}: {
  initial: PayLaterSettings;
  currency: string;
  save: (input: { isOn: boolean; defaultLimit: string }) => Promise<Done>;
}) {
  const formats = useFormats();
  const [isOn, setIsOn] = useState(initial.is_on);
  const [limit, setLimit] = useState(String(initial.default_limit ?? 0));
  const [saved, setSaved] = useState(false);
  const { busy, errors, run } = useAction();
  const raw = limit.trim();
  const bad = raw !== "" && !/^0+(\.0{1,2})?$/.test(raw) && !parseAmount(raw);
  return (
    <div className="app-stack money-screen" aria-busy={busy}>
      <PageHeader title={t("money.payLater.settingsTitle")} breadcrumbs={[t("money.nav.group")]} />
      <p className="money-muted">{t("money.payLater.settingsHelp")}</p>
      <form
        className="money-panel money-form"
        onSubmit={(e) => {
          e.preventDefault();
          setSaved(false);
          void run(() => save({ isOn, defaultLimit: limit })).then((r) => setSaved(r !== null));
        }}
      >
        <MoneyErrors errors={errors} />
        <Toggle
          checked={isOn}
          onChange={setIsOn}
          label={t("money.payLater.switch")}
          hint={t("money.payLater.switchHelp")}
        />
        <Field
          label={t("money.payLater.defaultLimit")}
          hint={t("money.payLater.defaultLimitHelp")}
          error={bad ? t("money.errors.amount_invalid") : undefined}
        >
          <Input
            value={limit}
            inputMode="decimal"
            mono
            maxLength={13}
            invalid={bad}
            onChange={(e) => setLimit(e.target.value.replace(/[^0-9.,]/g, ""))}
            autoComplete="off"
          />
        </Field>
        <MoneyLine
          label={t("money.payLater.totalOwed")}
          value={formats.money(initial.total_owed, currency)}
        />
        <div className="money-actions money-actions--end">
          <ActionButton type="submit" variant="primary" busy={busy} done={saved}>
            {t("money.payLater.saveSettings")}
          </ActionButton>
        </div>
      </form>
      <Link className="money-link" href="/money/pay-later">
        {t("money.payLater.back")}
      </Link>
    </div>
  );
}
