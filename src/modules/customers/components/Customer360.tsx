"use client";
import { fitPhoto } from "@/core/files/fit-photo";
import { openStored } from "@/core/ui/no-connection";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useState } from "react";
import { FileRemovalStatus } from "./FileRemovalStatus";
import { ActionButton, Badge, Button, Card, Input, PageHeader, Select, Tabs } from "@/core/ui";
import { PageSkeleton } from "@/core/ui/page-skeleton";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { HistoryTab } from "./HistoryTab";
import { Segmented } from "./Segmented";
import { ReasonDialog } from "./ReasonDialog";
import { AddressFields, addressProblems, cleanAddress, emptyAddress } from "./AddressFields";
import { useAddressSetup } from "@/core/address/AddressSetup";
import { wordsMapsUrl } from "@/core/address/maps";
import { errorText } from "./format";
import { PhoneInput } from "@/core/phone/PhoneInput";
import {
  GENDERS,
  SOURCES,
  type Address,
  type AddressInput,
  type Attachment,
  type BranchOption,
  type CustomerDetail,
  type CustomerEdit,
  type FlagType,
  type Gender,
  type Note,
  type Source,
} from "../types";
import { useFormats } from "@/core/regional/RegionalProvider";
import { displayPhone, isPhoneMaskOn } from "@/core/phone";
import { laterWindow } from "@/core/ui/later";

// The windows that open on a press come after the page (DL-6240).
const windows = () => import("./ActionDialogs");
const AnonymiseDialog = laterWindow(() => windows().then((m) => m.AnonymiseDialog));
const ChangeMobileDialog = laterWindow(() => windows().then((m) => m.ChangeMobileDialog));
const MergeDialog = laterWindow(() => windows().then((m) => m.MergeDialog));

type TabId = "profile" | "addresses" | "notes" | "photos" | "history";
type Pending =
  | { kind: "removeFlag"; id: string }
  | { kind: "deleteAddress"; id: string }
  | { kind: "deleteNote"; id: string }
  | { kind: "deletePhoto"; id: string }
  | null;

/** Customer 360 (Phase 1 section 6.1): profile, addresses, flags, notes, photos and history. */
export function Customer360({ id }: { id: string }) {
  const { repo, viewer } = useCustomers();
  const t = useLabelled();
  const router = useRouter();
  const [detail, setDetail] = useState<CustomerDetail | null | undefined>(undefined);
  const [flagTypes, setFlagTypes] = useState<FlagType[]>([]);
  const [branches, setBranches] = useState<BranchOption[]>([]);
  const [tab, setTab] = useState<TabId>("profile");
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState<Pending>(null);
  const [dialog, setDialog] = useState<null | "mobile" | "merge" | "anonymise">(null);
  const [mergeOther, setMergeOther] = useState<string | null>(null);

  const load = useCallback(() => {
    return repo
      .get(id)
      .then(setDetail)
      .catch((e) => {
        setError(errorText(e));
        setDetail(null);
      });
  }, [repo, id]);

  useEffect(() => {
    load();
    repo
      .flagTypes()
      .then(setFlagTypes)
      .catch(() => setFlagTypes([]));
    repo
      .branches()
      .then(setBranches)
      .catch(() => setBranches([]));
  }, [load, repo]);

  const run = async (fn: () => Promise<unknown>) => {
    setError(null);
    try {
      await fn();
      // The button keeps turning until the record on screen is the new one (section 25.4).
      await load();
    } catch (e) {
      setError(errorText(e));
      throw e;
    }
  };

  if (detail === undefined) return <PageSkeleton shape="detail" />;
  if (detail === null)
    return (
      <div className="cust-page">
        <p className="app-empty">{error ?? t("customers.detail.notFound")}</p>
        <Link href="/customers">{t("customers.detail.back")}</Link>
      </div>
    );

  const c = detail.customer;
  const isActive = c.status === "active";
  const canEdit = isActive && viewer.permissions.edit;
  const canAddToRecord = isActive && viewer.permissions.view;

  return (
    <div className="cust-page">
      <PageHeader
        // Removing personal details stays in the page, never in the top bar (PR 117 review N3).
        liftActions={false}
        title={c.name}
        breadcrumbs={[t("customers.list.title")]}
        meta={
          c.mobile ? (
            <a className="cust-phone" href={`tel:${c.mobile}`}>
              {displayPhone(c.mobile)}
            </a>
          ) : null
        }
        actions={
          isActive ? (
            <div className="cust-actions">
              {viewer.permissions.changeMobile ? (
                <Button variant="secondary" onClick={() => setDialog("mobile")}>
                  {t("customers.detail.changeMobile")}
                </Button>
              ) : null}
              {viewer.permissions.merge ? (
                <Button
                  variant="secondary"
                  onClick={() => (setMergeOther(null), setDialog("merge"))}
                >
                  {t("customers.detail.merge")}
                </Button>
              ) : null}
              {viewer.permissions.anonymise ? (
                <Button variant="danger" onClick={() => setDialog("anonymise")}>
                  {t("customers.detail.anonymise")}
                </Button>
              ) : null}
            </div>
          ) : null
        }
        tabs={
          <Tabs
            value={tab}
            onChange={(v) => setTab(v as TabId)}
            items={[
              { id: "profile", label: t("customers.detail.tabs.profile") },
              {
                id: "addresses",
                label: t("customers.detail.tabs.addresses"),
                count: detail.addresses.filter(live).length,
              },
              {
                id: "notes",
                label: t("customers.detail.tabs.notes"),
                count: detail.notes.filter(live).length,
              },
              {
                id: "photos",
                label: t("customers.detail.tabs.photos"),
                count: detail.attachments.filter(live).length,
              },
              { id: "history", label: t("customers.detail.tabs.history") },
            ]}
          />
        }
      />

      {c.status === "merged" && c.merged_into_customer_id ? (
        <p className="cust-banner" role="status">
          {t("customers.detail.mergedInto")}{" "}
          <Link href={`/customers/${c.merged_into_customer_id}`}>
            {t("customers.detail.openKept")}
          </Link>
        </p>
      ) : null}
      {c.status === "anonymised" ? (
        <p className="cust-banner" role="status">
          {t("customers.detail.anonymised")}
        </p>
      ) : null}
      {c.status === "anonymised" && viewer.permissions.anonymise ? (
        <FileRemovalStatus customerId={c.id} />
      ) : null}
      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}

      <FlagsCard
        detail={detail}
        flagTypes={flagTypes}
        canAdd={canAddToRecord}
        canRemove={isActive && viewer.permissions.removeFlag}
        onAdd={(ftId) => run(() => repo.addFlag(c.id, ftId))}
        onRemove={(fid) => setPending({ kind: "removeFlag", id: fid })}
      />

      {tab === "profile" ? (
        <ProfileCard
          detail={detail}
          branches={branches}
          canEdit={canEdit}
          onSave={(p) => run(() => repo.update(c.id, p))}
        />
      ) : null}
      {tab === "addresses" ? (
        <AddressesCard
          addresses={detail.addresses}
          canEdit={canEdit}
          onAdd={(a) => run(() => repo.addAddress(c.id, a))}
          onUpdate={(aid, a) => run(() => repo.updateAddress(aid, a))}
          onDelete={(aid) => setPending({ kind: "deleteAddress", id: aid })}
        />
      ) : null}
      {tab === "notes" ? (
        <NotesCard
          notes={detail.notes}
          canAdd={canAddToRecord}
          staffId={viewer.staffId}
          isOwner={viewer.isOwner}
          onAdd={(body) => run(() => repo.addNote(c.id, body))}
          onEdit={(nid, body) => run(() => repo.editNote(nid, body))}
          onDelete={(nid) => setPending({ kind: "deleteNote", id: nid })}
        />
      ) : null}
      {tab === "photos" ? (
        <PhotosCard
          photos={detail.attachments}
          canAdd={canAddToRecord}
          staffId={viewer.staffId}
          isOwner={viewer.isOwner}
          onAdd={(f) => run(() => repo.addPhoto(c.id, f))}
          onOpen={(a) => repo.photoUrl(a)}
          onDelete={(pid) => setPending({ kind: "deletePhoto", id: pid })}
        />
      ) : null}
      {tab === "history" ? <HistoryTab customerId={c.id} /> : null}

      <ReasonDialog
        open={pending !== null}
        title={pending ? t(`customers.confirm.${pending.kind}.title`) : ""}
        description={pending ? t(`customers.confirm.${pending.kind}.description`) : undefined}
        confirmLabel={pending ? t(`customers.confirm.${pending.kind}.action`) : ""}
        onClose={() => setPending(null)}
        onConfirm={async (reason) => {
          const p = pending!;
          await run(() =>
            p.kind === "removeFlag"
              ? repo.removeFlag(p.id, reason)
              : p.kind === "deleteAddress"
                ? repo.deleteAddress(p.id, reason)
                : p.kind === "deleteNote"
                  ? repo.deleteNote(p.id, reason)
                  : repo.deletePhoto(p.id, reason),
          );
        }}
      />
      {dialog === "mobile" ? (
        <ChangeMobileDialog
          open
          customer={c}
          onClose={() => setDialog(null)}
          onChanged={load}
          onOfferMerge={(other) => {
            setMergeOther(other);
            setDialog(viewer.permissions.merge ? "merge" : null);
          }}
        />
      ) : null}
      {dialog === "merge" ? (
        <MergeDialog
          open
          customer={c}
          presetOtherId={mergeOther}
          onClose={() => setDialog(null)}
          onMerged={(kept) => {
            setDialog(null);
            if (kept === c.id) load();
            else router.push(`/customers/${kept}`);
          }}
        />
      ) : null}
      {dialog === "anonymise" ? (
        <AnonymiseDialog open customer={c} onClose={() => setDialog(null)} onDone={load} />
      ) : null}
    </div>
  );
}

const live = (r: { deleted_at: string | null; erased_at: string | null }) =>
  !r.deleted_at && !r.erased_at;

function FlagsCard({
  detail,
  flagTypes,
  canAdd,
  canRemove,
  onAdd,
  onRemove,
}: {
  detail: CustomerDetail;
  flagTypes: FlagType[];
  canAdd: boolean;
  canRemove: boolean;
  onAdd: (flagTypeId: string) => Promise<unknown> | void;
  onRemove: (customerFlagId: string) => void;
}) {
  const t = useLabelled();
  const [pick, setPick] = useState("");
  const on = detail.flags.filter((f) => !f.removed_at);
  const typeOf = (id: string) => flagTypes.find((f) => f.id === id);
  const available = flagTypes.filter(
    (f) => f.is_active && !on.some((o) => o.flag_type_id === f.id),
  );
  return (
    <Card title={t("customers.flags.title")}>
      <div className="cust-flag-row">
        {on.length === 0 ? <span className="cust-muted">{t("customers.flags.none")}</span> : null}
        {on.map((f) => (
          <span key={f.id} className="cust-flag">
            <Badge tone={typeOf(f.flag_type_id)?.tone ?? "warn"} dot={false}>
              {typeOf(f.flag_type_id)?.name ?? ""}
            </Badge>
            {canRemove ? (
              <Button
                variant="ghost"
                size="sm"
                onClick={() => onRemove(f.id)}
                title={t("customers.flags.remove")}
              >
                {t("customers.flags.remove")}
              </Button>
            ) : null}
          </span>
        ))}
      </div>
      {canAdd && available.length ? (
        <div className="cust-inline-form">
          <Field label={t("customers.flags.add")}>
            <Select
              value={pick}
              onChange={(e) => setPick(e.target.value)}
              options={[
                { value: "", label: t("customers.flags.choose") },
                ...available.map((f) => ({ value: f.id, label: f.name })),
              ]}
            />
          </Field>
          <ActionButton
            variant="secondary"
            disabled={!pick}
            onAction={() => {
              const done = onAdd(pick);
              setPick("");
              return done;
            }}
          >
            {t("customers.flags.addButton")}
          </ActionButton>
        </div>
      ) : null}
    </Card>
  );
}

function ProfileCard({
  detail,
  branches,
  canEdit,
  onSave,
}: {
  detail: CustomerDetail;
  branches: BranchOption[];
  canEdit: boolean;
  onSave: (p: CustomerEdit) => Promise<void>;
}) {
  const t = useLabelled();
  const { viewer } = useCustomers();
  const c = detail.customer;
  const initial = useMemo<CustomerEdit>(
    () => ({
      name: c.name,
      alternate_phone: c.alternate_phone ?? "",
      gender: c.gender,
      date_of_birth: c.date_of_birth ?? "",
      preferred_branch_id: c.preferred_branch_id ?? "",
      source: c.source,
    }),
    [c],
  );
  const [form, setForm] = useState<CustomerEdit>(initial);
  // Other values from the server (a save, a new number of the same person) fill the form again. The
  // card itself stays, so its button can say "Saved".
  const stored = JSON.stringify(initial);
  const [shown, setShown] = useState(stored);
  if (stored !== shown) {
    setShown(stored);
    setForm(initial);
  }
  const [saved, setSaved] = useState(false);
  const dirty = JSON.stringify(form) !== stored;
  const set = <K extends keyof CustomerEdit>(k: K, v: CustomerEdit[K]) => (
    setSaved(false),
    setForm((f) => ({ ...f, [k]: v }))
  );
  return (
    <Card
      title={t("customers.detail.profileTitle")}
      footer={
        canEdit ? (
          <div className="cust-actions">
            <ActionButton
              variant="primary"
              done={saved}
              disabled={!dirty || !form.name?.trim()}
              onAction={() =>
                onSave({
                  ...form,
                  name: form.name?.trim(),
                  alternate_phone: form.alternate_phone?.trim() || null,
                  date_of_birth: form.date_of_birth || null,
                  preferred_branch_id: form.preferred_branch_id || null,
                })
                  .then(() => setSaved(true))
                  .catch(() => undefined)
              }
            >
              {t("customers.common.save")}
            </ActionButton>
          </div>
        ) : undefined
      }
    >
      <div className="cust-form-grid">
        <Field label={t("customers.fields.name")} required>
          <Input
            value={form.name ?? ""}
            disabled={!canEdit}
            maxLength={120}
            onChange={(e) => set("name", e.target.value)}
          />
        </Field>
        <Field label={t("customers.fields.mobile")} hint={t("customers.detail.mobileHint")}>
          {/* Never typed here, so it follows the company's "Hide phone numbers" switch (DL-3471). */}
          {isPhoneMaskOn() ? (
            <Input value={displayPhone(c.mobile)} disabled />
          ) : (
            <PhoneInput
              value={c.mobile ?? ""}
              defaultCode={viewer.countryCode}
              disabled
              onChange={() => undefined}
            />
          )}
        </Field>
        <Field label={t("customers.fields.alternatePhone")}>
          {!canEdit && isPhoneMaskOn() ? (
            <Input value={displayPhone(c.alternate_phone)} disabled />
          ) : (
            <PhoneInput
              disabled={!canEdit}
              value={form.alternate_phone ?? ""}
              defaultCode={viewer.countryCode}
              onChange={(v) => set("alternate_phone", v)}
            />
          )}
        </Field>
        <Field label={t("customers.fields.dateOfBirth")}>
          <Input
            type="date"
            disabled={!canEdit}
            value={form.date_of_birth ?? ""}
            onChange={(e) => set("date_of_birth", e.target.value)}
          />
        </Field>
        <div className="cust-span-2">
          <Field label={t("customers.fields.gender")}>
            {canEdit ? (
              <Segmented<Gender>
                label={t("customers.fields.gender")}
                value={(form.gender ?? "not_given") as Gender}
                onChange={(v) => set("gender", v)}
                options={GENDERS.map((g) => ({ value: g, label: t(`customers.genders.${g}`) }))}
              />
            ) : (
              <Input value={t(`customers.genders.${c.gender}`)} disabled />
            )}
          </Field>
        </div>
        <Field label={t("customers.fields.preferredBranch")}>
          <Select
            disabled={!canEdit}
            value={form.preferred_branch_id ?? ""}
            onChange={(e) => set("preferred_branch_id", e.target.value)}
            options={[
              { value: "", label: t("customers.common.none") },
              ...branches.map((b) => ({ value: b.id, label: b.name })),
            ]}
          />
        </Field>
        <Field label={t("customers.fields.source")}>
          <Select
            disabled={!canEdit}
            value={form.source ?? "phone"}
            onChange={(e) => set("source", e.target.value as Source)}
            options={SOURCES.map((s) => ({ value: s, label: t(`customers.sources.${s}`) }))}
          />
        </Field>
      </div>
    </Card>
  );
}

function AddressesCard({
  addresses,
  canEdit,
  onAdd,
  onUpdate,
  onDelete,
}: {
  addresses: Address[];
  canEdit: boolean;
  onAdd: (a: AddressInput) => Promise<void>;
  onUpdate: (id: string, a: Partial<AddressInput>) => Promise<void>;
  onDelete: (id: string) => void;
}) {
  const t = useLabelled();
  const [editing, setEditing] = useState<string | "new" | null>(null);
  const setup = useAddressSetup();
  const [form, setForm] = useState<AddressInput>(() => emptyAddress(setup.defaults));
  const [touched, setTouched] = useState(false);
  // Saved before addresses had parts: the old text is line 1 and there is no city yet.
  const [legacy, setLegacy] = useState(false);
  const shown = addresses.filter(live);
  const problems = addressProblems(form, true, setup.catalogue);
  const start = (a?: Address) => {
    setTouched(false);
    setEditing(a ? a.id : "new");
    setLegacy(!!a && !a.city);
    setForm(
      a
        ? {
            label: a.label,
            label_text: a.label_text ?? "",
            address_line1: a.address_line1 ?? a.address_text,
            address_line2: a.address_line2 ?? "",
            address_line3: a.address_line3 ?? "",
            city: a.city ?? "",
            state_code: a.state_code ?? "",
            country_code: a.country_code ?? setup.defaults.countryCode,
            map_link: a.map_link ?? "",
            landmark: a.landmark ?? "",
            pin_code: a.pin_code ?? "",
          }
        : emptyAddress(setup.defaults),
    );
  };
  const save = async () => {
    setTouched(true);
    if (Object.keys(problems).length) return;
    const clean = cleanAddress(form, setup.catalogue);
    // A changed map link means new coordinates: the database works them out again.
    const body = { ...clean, latitude: null, longitude: null };
    await (editing === "new" ? onAdd(body) : onUpdate(editing!, body))
      .then(() => setEditing(null))
      .catch(() => undefined);
  };
  return (
    <Card
      title={t("customers.detail.addressesTitle")}
      actions={
        canEdit && editing === null ? (
          <Button variant="secondary" onClick={() => start()}>
            {t("customers.address.add")}
          </Button>
        ) : undefined
      }
    >
      {editing ? (
        <div className="cust-form">
          <AddressFields
            value={form}
            onChange={setForm}
            errors={touched ? problems : {}}
            legacy={legacy}
          />
          <div className="cust-actions">
            <Button variant="ghost" onClick={() => setEditing(null)}>
              {t("customers.common.cancel")}
            </Button>
            <ActionButton variant="primary" doneLabel={false} onAction={save}>
              {t("customers.common.save")}
            </ActionButton>
          </div>
        </div>
      ) : null}
      {shown.length === 0 && !editing ? (
        <p className="cust-muted">{t("customers.address.none")}</p>
      ) : null}
      <ul className="cust-list">
        {shown.map((a) => (
          <li key={a.id} className="cust-list__item">
            <div className="cust-list__main">
              <div className="cust-list__title">
                <strong>
                  {a.label === "other" && a.label_text
                    ? a.label_text
                    : t(`customers.address.labels.${a.label}`)}
                </strong>
                {a.is_default ? (
                  <Badge tone="brand" dot={false}>
                    {t("customers.address.default")}
                  </Badge>
                ) : null}
              </div>
              <div>{`${a.address_text} · ${a.pin_code ?? ""}`}</div>
              {a.landmark ? <div className="cust-muted">{a.landmark}</div> : null}
              <div className="cust-muted">
                {a.location_source
                  ? t(`customers.address.source.${a.location_source}`)
                  : t("customers.address.source.none")}
                {a.latitude !== null ? (
                  <>
                    {" · "}
                    <a
                      href={
                        a.location_source === "pincode_centre"
                          ? wordsMapsUrl([a.address_text, a.pin_code])
                          : `https://www.google.com/maps?q=${a.latitude},${a.longitude}`
                      }
                      target="_blank"
                      rel="noreferrer"
                    >
                      {t("customers.address.openMap")}
                    </a>
                  </>
                ) : null}
              </div>
            </div>
            {canEdit && !editing ? (
              <div className="cust-actions">
                {!a.is_default ? (
                  <Button
                    variant="ghost"
                    size="sm"
                    onClick={() => onUpdate(a.id, { is_default: true }).catch(() => undefined)}
                  >
                    {t("customers.address.makeDefault")}
                  </Button>
                ) : null}
                <Button variant="ghost" size="sm" onClick={() => start(a)}>
                  {t("customers.common.edit")}
                </Button>
                <Button variant="ghost" size="sm" onClick={() => onDelete(a.id)}>
                  {t("customers.common.delete")}
                </Button>
              </div>
            ) : null}
          </li>
        ))}
      </ul>
    </Card>
  );
}

const within24h = (iso: string) => Date.parse(iso) > Date.now() - 86400000;

function NotesCard({
  notes,
  canAdd,
  staffId,
  isOwner,
  onAdd,
  onEdit,
  onDelete,
}: {
  notes: Note[];
  canAdd: boolean;
  staffId: string | null;
  isOwner: boolean;
  onAdd: (body: string) => Promise<void>;
  onEdit: (id: string, body: string) => Promise<void>;
  onDelete: (id: string) => void;
}) {
  const formats = useFormats();
  const t = useLabelled();
  const [body, setBody] = useState("");
  const [editing, setEditing] = useState<{ id: string; body: string } | null>(null);
  const shown = notes.filter(live);
  return (
    <Card title={t("customers.detail.notesTitle")}>
      {canAdd ? (
        <div className="cust-form">
          <Field label={t("customers.notes.new")}>
            <textarea
              className="cust-textarea"
              rows={3}
              maxLength={4000}
              value={body}
              onChange={(e) => setBody(e.target.value)}
            />
          </Field>
          <div className="cust-actions">
            <ActionButton
              variant="secondary"
              disabled={!body.trim()}
              onAction={() => onAdd(body.trim()).then(() => setBody(""))}
            >
              {t("customers.notes.add")}
            </ActionButton>
          </div>
        </div>
      ) : null}
      {shown.length === 0 ? <p className="cust-muted">{t("customers.notes.none")}</p> : null}
      <ul className="cust-list">
        {shown.map((n) => {
          const mine =
            canAdd && n.created_by !== null && n.created_by === staffId && within24h(n.created_at);
          return (
            <li key={n.id} className="cust-list__item">
              <div className="cust-list__main">
                <div className="cust-muted">{formats.dateTime(n.created_at)}</div>
                {editing?.id === n.id ? (
                  <textarea
                    className="cust-textarea"
                    rows={3}
                    maxLength={4000}
                    value={editing.body}
                    aria-label={t("customers.notes.editLabel")}
                    onChange={(e) => setEditing({ id: n.id, body: e.target.value })}
                  />
                ) : (
                  <p className="cust-note">{n.body}</p>
                )}
              </div>
              <div className="cust-actions">
                {editing?.id === n.id ? (
                  <>
                    <Button variant="ghost" size="sm" onClick={() => setEditing(null)}>
                      {t("customers.common.cancel")}
                    </Button>
                    <ActionButton
                      variant="secondary"
                      size="sm"
                      doneLabel={false}
                      disabled={!editing.body.trim()}
                      onAction={() =>
                        onEdit(n.id, editing.body.trim())
                          .then(() => setEditing(null))
                          .catch(() => undefined)
                      }
                    >
                      {t("customers.common.save")}
                    </ActionButton>
                  </>
                ) : (
                  <>
                    {mine ? (
                      <Button
                        variant="ghost"
                        size="sm"
                        onClick={() => setEditing({ id: n.id, body: n.body })}
                      >
                        {t("customers.common.edit")}
                      </Button>
                    ) : null}
                    {mine || (canAdd && isOwner) ? (
                      <Button variant="ghost" size="sm" onClick={() => onDelete(n.id)}>
                        {t("customers.common.delete")}
                      </Button>
                    ) : null}
                  </>
                )}
              </div>
            </li>
          );
        })}
      </ul>
    </Card>
  );
}

function PhotosCard({
  photos,
  canAdd,
  staffId,
  isOwner,
  onAdd,
  onOpen,
  onDelete,
}: {
  photos: Attachment[];
  canAdd: boolean;
  staffId: string | null;
  isOwner: boolean;
  onAdd: (f: File) => Promise<void>;
  onOpen: (a: Attachment) => Promise<string | null>;
  onDelete: (id: string) => void;
}) {
  const formats = useFormats();
  const t = useLabelled();
  const [problem, setProblem] = useState<string | null>(null);
  const [sending, setSending] = useState(false);
  const shown = photos.filter(live);
  return (
    <Card title={t("customers.detail.photosTitle")}>
      {canAdd ? (
        <div className="cust-form">
          <Field label={t("customers.photos.add")} hint={t("customers.photos.hint")}>
            <input
              className="cust-file"
              type="file"
              accept="image/jpeg,image/png,image/webp,image/heic,application/pdf"
              onChange={async (e) => {
                const picked = e.target.files?.[0];
                e.target.value = "";
                if (!picked) return;
                setSending(true);
                const f = await fitPhoto(picked);
                setSending(false);
                if (f.size > 5 * 1024 * 1024) {
                  setProblem(t("customers.photos.tooBig"));
                  return;
                }
                setProblem(null);
                setSending(true);
                onAdd(f)
                  .catch(() => undefined)
                  .finally(() => setSending(false));
              }}
            />
          </Field>
          {sending ? (
            <p className="cust-muted" role="status">
              {t("core.feel.sending")}
            </p>
          ) : null}
          {problem ? <p className="cust-error">{problem}</p> : null}
        </div>
      ) : null}
      {shown.length === 0 ? <p className="cust-muted">{t("customers.photos.none")}</p> : null}
      <ul className="cust-list">
        {shown.map((p) => {
          const mine =
            canAdd && p.created_by !== null && p.created_by === staffId && within24h(p.created_at);
          return (
            <li key={p.id} className="cust-list__item">
              <div className="cust-list__main">
                <strong>{p.file_name}</strong>
                <span className="cust-muted">{formats.dateTime(p.created_at)}</span>
              </div>
              <div className="cust-actions">
                <ActionButton
                  doneLabel={false}
                  busyLabel={t("core.feel.working")}
                  variant="ghost"
                  size="sm"
                  onAction={() => openStored(() => onOpen(p))}
                >
                  {t("customers.photos.open")}
                </ActionButton>
                {mine || (canAdd && isOwner) ? (
                  <Button variant="ghost" size="sm" onClick={() => onDelete(p.id)}>
                    {t("customers.common.delete")}
                  </Button>
                ) : null}
              </div>
            </li>
          );
        })}
      </ul>
    </Card>
  );
}
