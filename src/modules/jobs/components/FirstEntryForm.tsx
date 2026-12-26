"use client";
import { keyed, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import {
  ActionButton,
  Button,
  Dialog,
  Input,
  PageHeader,
  Select,
  Toggle,
  ToggleList,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { ExistingCustomerCard, MobileLookup } from "@/modules/customers/components/MobileLookup";
import { OpenOrders } from "@/modules/customers/components/OpenOrders";
import {
  AddressFields,
  addressProblems,
  cleanAddress,
  emptyAddress,
  isBlankAddress,
} from "@/modules/customers/components/AddressFields";
import { useAddressSetup } from "@/core/address/AddressForm";
import { Field } from "@/modules/customers/components/Field";
import { Segmented } from "@/modules/customers/components/Segmented";
import { isCompleteMobile, normalisePhone } from "@/modules/customers/lib/phone";
import { isMapLink } from "@/modules/customers/lib/mapLink";
import { MapLinkButtons } from "./MapLinkButtons";
import { EntryLocation } from "@/modules/locate/components/EntryLocation";
import { postLocate } from "@/modules/locate/components/client";
import type { AddressInput, CustomerCard, Viewer } from "@/modules/customers/types";
import {
  DEFER_REASONS,
  LOCATION_KINDS,
  ORDER_SOURCES,
  addressChoice,
  type BranchOption,
  type DuplicateJob,
  type JobsErrorKey,
  type JobsResult,
  type LocationKind,
  type Person,
  type WorkspaceOption,
} from "../model";
import { closedReason, type BranchCalendar } from "@/modules/branch-hours/model";
import { ClosedDayNote } from "@/modules/branch-hours/ui/BranchHoursPanel";
import { DuplicateWarning } from "./DuplicateWarning";
import { OutsideAreaWarning } from "@/modules/field-extras/ui/OutsideAreaWarning";
import type { FieldExtrasResult, PinState } from "@/modules/field-extras/model";
import { ErrorList } from "./ErrorList";
import { EntryFieldBox, EntryPhotos, EntrySlot } from "./EntryExtrasParts";
import {
  fieldProblem,
  photoRoom,
  saveExtras,
  type EntryExtraActions,
  type EntryExtras,
} from "../entry-extras";
import { ReferredByPicker } from "@/modules/referrals/components/ReferredByPicker";
import type { ReferrerMatch } from "@/modules/referrals/model";
import { PaymentChoice } from "@/modules/money/components/CollectDialog";
import { AdvanceNow, advanceModes, advanceProblem } from "@/modules/money/components/AdvanceNow";
import type { PanelMode } from "@/modules/money/model";

export interface EntryPayload {
  branchId: string;
  workspaceIds: string[];
  mobile: string | null;
  isNumberPending: boolean;
  customerName: string | null;
  addressId: string | null;
  newAddress: AddressInput | null;
  isAtCustomerHome: boolean;
  orderSource: string;
  requestedOn: string | null;
  requestedWindow: string | null;
  needsText: string;
  isDeferred: boolean;
  deferReason: string | null;
  deferReasonText: string | null;
  deferOffer: string | null;
  callBackOn: string | null;
  /** Given when staff continue past the duplicate warning. */
  duplicateReason?: string | null;
  personId: string | null;
  personName: string | null;
  personRelation: string | null;
  locationKind: LocationKind;
  locationLink: string | null;
}

/** Brings the first box with an error into view, with the cursor in it. */
function openFirstProblem(form: HTMLElement | null) {
  const error = form?.querySelector(".hd-field__error, .jobs-field-error, [data-save-problem]");
  if (!error) return;
  const box = error
    .closest(".hd-field")
    ?.querySelector<HTMLElement>("input, textarea, select, button");
  (box ?? error).scrollIntoView?.({ block: "center" });
  box?.focus({ preventScroll: true });
}

/** "Who is it for": the number holder, one of the people listed under the number, or someone new. */
const HOLDER = "holder";
const NEW_PERSON = "new";

type Created = {
  jobs: Array<{ id: string; job_number: string; workspace_id?: string }>;
  /** Where to go after saving, when the caller (for example a lead's convert) says so. */
  next?: string;
};

/** Seconds the "this makes a trip" warning keeps Continue switched off, so it is read. */
const TRIP_WARNING_SECONDS = 5;

/**
 * First entry (Ibrahim's flow, step 1): one quick form for reception, in his order: the mobile
 * number first (it finds an existing customer at once, through the customers module's own
 * permission-checked lookup, so no duplicates are made), the name if the number is new, who on
 * that number it is for (several people may share one number, DL-320), the department or
 * service, then the address and how the location came (a Google Maps link can only be given now,
 * DL-321), and what is needed.
 */
export function FirstEntryForm(props: {
  branches: BranchOption[];
  workspaces: WorkspaceOption[];
  initialWorkspaceId: string | null;
  /** Filled in when a lead or a follow-up call is converted (Phase 2 section 4.3). */
  initialMobile?: string;
  initialName?: string;
  /** What was agreed already (a recurring order): the form starts with it. */
  initialPlan?: {
    branchId: string;
    addressId: string | null;
    personId: string | null;
    needs: string;
  };
  today: string;
  lastDay: string;
  viewer: Viewer;
  submit: WithKey<(input: EntryPayload) => Promise<JobsResult<Created>>>;
  listPeople: (customerId: string) => Promise<Person[]>;
  /** Advance payment or Pay on delivery for the orders just saved (DL-852). */
  setPaymentChoices?: (input: { jobIds: string[]; isAdvance: boolean }) => Promise<{ ok: boolean }>;
  /** Records an advance paid while the request is written down (DL-5707); left out for who may not. */
  takeAdvance?: {
    modes: PanelMode[];
    record: (input: {
      jobId: string;
      kind: "advance";
      modeId: string;
      amount: string;
      requestKey: string;
    }) => Promise<{ ok: boolean }>;
  };
  /** Closed weekdays and holidays per branch: a closed requested day warns, never blocks. */
  calendars?: BranchCalendar[];
  /** "Referred by" (Phase 3 section 7), given only while the company has referrals on. */
  referral?: WithKey<{
    find: (mobile: string) => Promise<ReferrerMatch[]>;
    record: (input: {
      jobId: string;
      kind: ReferrerMatch["kind"];
      referrerId: string;
    }) => Promise<{ ok: boolean }>;
  }>;
  /** Marks the orders just saved Urgent (Phase 3 section 8.2), in one save for all of them. */
  setUrgent?: (input: {
    jobIds: string[];
    isUrgent: boolean;
    reason: string | null;
    requestKey: string;
  }) => Promise<{ ok: boolean }>;
  /** The workspaces with free delivery in force for this mobile (Phase 3 section 8.1). */
  freeDeliveryFor?: (mobile: string) => Promise<string[]>;
  /** Is the address inside the branch's served pin codes? "outside" asks for a reason (Phase 3 section 12). */
  checkArea?: (input: {
    branchId: string;
    addressId: string | null;
    pinCode: string;
  }) => Promise<{ state: PinState; pin: string | null }>;
  /** Keeps that reason in the new orders' history. */
  logOutsideArea?: WithKey<
    (input: {
      jobIds: string[];
      pinCode: string;
      reason: string;
    }) => Promise<FieldExtrasResult<{ logged: number }>>
  >;
  /** Customer location by link (DL-1202): the company switch and its phone country code. */
  locate?: { on: boolean; countryCode: string };
  /** The workspace's own details, photos and the time slot, saved right after the orders (DL-5918). */
  extras?: EntryExtraActions;
}) {
  return (
    <CustomersProvider viewer={props.viewer}>
      <EntryForm {...props} />
    </CustomersProvider>
  );
}

function EntryForm({
  branches,
  workspaces,
  initialWorkspaceId,
  initialMobile,
  initialName,
  initialPlan,
  today,
  lastDay,
  submit,
  listPeople,
  setPaymentChoices,
  takeAdvance,
  calendars,
  referral,
  setUrgent,
  freeDeliveryFor,
  checkArea,
  logOutsideArea,
  locate,
  viewer,
  extras,
}: Parameters<typeof FirstEntryForm>[0]) {
  const router = useRouter();
  const [referred, setReferred] = useState(false);
  const [referrer, setReferrer] = useState<ReferrerMatch | null>(null);
  const [branchId, setBranchId] = useState(
    (branches.find((b) => b.id === initialPlan?.branchId) ?? branches[0])?.id ?? "",
  );
  const offered = workspaces.filter((w) => w.branchIds.includes(branchId));
  const [chosen, setChosen] = useState<string[]>(
    initialWorkspaceId ? [initialWorkspaceId] : offered.length === 1 ? [offered[0]!.id] : [],
  );
  const [mobile, setMobile] = useState(initialMobile ?? "");
  const [numberPending, setNumberPending] = useState(false);
  const [card, setCard] = useState<CustomerCard | null>(null);
  const [name, setName] = useState(initialName ?? "");
  const [addressId, setAddressId] = useState<string>("");
  const addressSetup = useAddressSetup();
  const [address, setAddress] = useState<AddressInput>(() => emptyAddress(addressSetup.defaults));
  const [atHome, setAtHome] = useState(true);
  const [source, setSource] = useState<string>("phone");
  const [requestedOn, setRequestedOn] = useState(today);
  const [window_, setWindow] = useState("");
  const [needs, setNeeds] = useState(initialPlan?.needs ?? "");
  const [deferred, setDeferred] = useState(false);
  const [deferReason, setDeferReason] = useState<string>("customer_not_ready");
  const [deferText, setDeferText] = useState("");
  const [deferOffer, setDeferOffer] = useState("");
  const [callBack, setCallBack] = useState(today);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [tripWarning, setTripWarning] = useState(false);
  const [duplicates, setDuplicates] = useState<DuplicateJob[] | null>(null);
  // Outside the branch's served pin codes: the pin code, and the reason given to go on (DL-957).
  const [outside, setOutside] = useState<string | null>(null);
  const areaReason = useRef<{ pin: string; reason: string } | null>(null);
  const [showProblems, setShowProblems] = useState(false);
  // Save sits at the foot of a long form: a refused save brings the first problem into view.
  const [attempt, setAttempt] = useState(0);
  const form = useRef<HTMLFormElement>(null);
  useEffect(() => {
    if (attempt) openFirstProblem(form.current);
  }, [attempt]);
  /** How the customer pays: null follows the workspace default (DL-850). */
  const [advance, setAdvance] = useState<boolean | null>(null);
  const advModes = advanceModes(takeAdvance?.modes ?? []);
  const [advAmount, setAdvAmount] = useState("");
  const [advMode, setAdvMode] = useState(
    (advModes.find((m) => m.is_cash_like) ?? advModes[0])?.id ?? "",
  );
  const [advKey] = useState(() => crypto.randomUUID());
  const [people, setPeople] = useState<Person[]>([]);
  const [personChoice, setPersonChoice] = useState<string>(HOLDER);
  const [personName, setPersonName] = useState("");
  const [personRelation, setPersonRelation] = useState("");
  const [locationKind, setLocationKind] = useState<LocationKind | null>(null);
  const [locationLink, setLocationLink] = useState("");
  const [urgent, setUrgentOn] = useState(false);
  const [urgentKey] = useState(() => crypto.randomUUID());
  const [freeWs, setFreeWs] = useState<string[]>([]);
  /** The location link sent during this entry, tied to its orders once saved (DL-1202). */
  const [locateRequest, setLocateRequest] = useState<string | null>(null);
  const [filled, setFilled] = useState<EntryExtras>({
    values: {},
    files: {},
    photos: [],
    slots: {},
  });
  /** A slot belongs to one location and one day: a change of either asks for it again. */
  const forgetSlots = () => setFilled((f) => ({ ...f, slots: {} }));
  // Workspaces not offered at the chosen branch are switched off.
  const changeBranch = (id: string) => {
    setBranchId(id);
    // A location link belongs to one branch: a new branch needs a new link (review S3).
    setLocateRequest(null);
    forgetSlots();
    setChosen((c) =>
      c.filter((w) => workspaces.some((x) => x.id === w && x.branchIds.includes(id))),
    );
  };
  // A found customer's default address is chosen; a new number starts a new address.
  const found = (next: CustomerCard | null) => {
    setCard(next);
    const def =
      next?.addresses.find((a) => a.id === initialPlan?.addressId) ??
      next?.addresses.find((a) => a.is_default) ??
      next?.addresses[0];
    setAddressId(def?.id ?? "");
    setPersonChoice(HOLDER);
    setPeople([]);
    setFreeWs([]);
    if (next?.mobile && freeDeliveryFor)
      void freeDeliveryFor(next.mobile)
        .then(setFreeWs)
        .catch(() => setFreeWs([]));
    if (next)
      void listPeople(next.id)
        .then((list) => {
          setPeople(list);
          const agreed = list.find((p) => p.id === initialPlan?.personId);
          if (agreed) setPersonChoice(agreed.id);
        })
        .catch(() => setPeople([]));
  };
  const chosenWs = offered.filter((w) => chosen.includes(w.id));
  // How the customer pays: the person's choice, else the chosen workspaces' default (DL-850).
  // Untouched, each order follows its own workspace. When the chosen workspaces disagree, show no
  // choice and say so, rather than a value that is not what will be saved (review S2).
  const defaults = new Set(chosenWs.map((w) => Boolean(w.isAdvanceDefault)));
  const mixedDefaults = advance === null && defaults.size > 1;
  const isAdvance: boolean | null =
    advance ?? (mixedDefaults ? null : chosenWs.some((w) => w.isAdvanceDefault));
  const needsAddress = chosenWs.some((w) => w.type === "product_delivery") || atHome;
  const hasService = chosenWs.some((w) => w.type === "service");
  const usingNewAddress = !addressId;
  // Shown exactly when it counts: a hidden, unused address never stops the save.
  const addressShown = usingNewAddress && (needsAddress || !isBlankAddress(address));
  const addrProblems = addressShown
    ? addressProblems(address, needsAddress, addressSetup.catalogue)
    : {};
  const nameMissing = (numberPending || !card) && !name.trim();
  const personMissing =
    !!card && !numberPending && personChoice === NEW_PERSON && !personName.trim();
  const chosenAddress = !usingNewAddress
    ? card?.addresses.find((a) => a.id === addressId)
    : undefined;
  const savedLink = chosenAddress?.map_link ?? null;
  const isLead = chosenWs.some((w) => w.isPendingLeadsOn);
  // An advance is taken here only on an order: a request that is first confirmed has no bill yet.
  const canTakeAdvance = isAdvance === true && advModes.length > 0 && !isLead;
  const advProblem = canTakeAdvance && advanceProblem(advAmount);
  // A service at the branch needs no location; otherwise staff say how it came.
  const kind: LocationKind | null = needsAddress
    ? (locationKind ?? (savedLink ? "map_link" : null))
    : "none";
  const linkTyped = locationLink.trim();
  const linkNeeded = kind === "map_link" && !savedLink;
  const linkProblem =
    kind === "map_link" && (linkTyped ? !isMapLink(linkTyped) : linkNeeded)
      ? "location_link_invalid"
      : null;
  // Every required box says what is wrong with it, before anything is sent.
  const typedMobile = normalisePhone(mobile, viewer.countryCode);
  const mobileProblem = numberPending
    ? null
    : !typedMobile
      ? "mobile_required"
      : isCompleteMobile(typedMobile, viewer.countryCode)
        ? null
        : "mobile_invalid";
  const dateProblem = !requestedOn || requestedOn < today || requestedOn > lastDay;
  const callBackProblem = deferred && (!callBack || callBack < today);
  const ownFields = extras ? chosenWs.flatMap((w) => w.fields ?? []) : [];
  const room = photoRoom(chosenWs, filled);
  const fieldsWrong = room < 0 || ownFields.some((f) => fieldProblem(f, filled.values[f.id]));
  // A request that waits for the customer has no time yet, so no slot is held for it.
  const slotted =
    extras && !deferred ? chosenWs.filter((w) => (w.slotBranchIds ?? []).includes(branchId)) : [];
  const slots = Object.fromEntries(
    slotted.flatMap((w) => (filled.slots[w.id] ? [[w.id, filled.slots[w.id]!]] : [])),
  );
  // The slot is the time: once every order has one, the free-text window has nothing to say.
  const allSlotted = chosenWs.length > 0 && chosenWs.every((w) => slots[w.id]);
  const deferWordsProblem = deferred && deferReason === "other" && !deferText.trim();
  const locationKinds = LOCATION_KINDS.filter(
    (k) => k !== "none" && (k !== "location_link" || locate?.on),
  );
  // "Send location link" needs a link sent before saving (DL-1202).
  const locateProblem = kind === "location_link" && !locateRequest;
  const payload = (): EntryPayload => ({
    branchId,
    workspaceIds: chosen,
    mobile: numberPending ? null : mobile.replace(/[^\d+]/g, ""),
    isNumberPending: numberPending,
    customerName: name.trim() || null,
    addressId: addressId || null,
    newAddress:
      usingNewAddress && !isBlankAddress(address)
        ? cleanAddress(address, addressSetup.catalogue)
        : null,
    isAtCustomerHome: atHome,
    orderSource: source,
    requestedOn,
    requestedWindow: allSlotted ? null : window_.trim() || null,
    needsText: needs.trim(),
    isDeferred: deferred,
    deferReason: deferred ? deferReason : null,
    deferReasonText: deferred ? deferText.trim() || null : null,
    deferOffer: deferred ? deferOffer.trim() || null : null,
    callBackOn: deferred ? callBack : null,
    personId:
      card && !numberPending && personChoice !== HOLDER && personChoice !== NEW_PERSON
        ? personChoice
        : null,
    personName:
      card && !numberPending && personChoice === NEW_PERSON ? personName.trim() || null : null,
    personRelation:
      card && !numberPending && personChoice === NEW_PERSON ? personRelation.trim() || null : null,
    locationKind: kind ?? "none",
    locationLink: kind === "map_link" ? linkTyped || null : null,
  });
  const send = async (duplicateReason: string | null = null) => {
    setTripWarning(false);
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(submit, "EntryForm.submit")({ ...payload(), duplicateReason });
    // On success the button stays busy until the next page shows (section 25.4).
    if (!r.ok) {
      setBusy(false);
      // Duplicate guard: show the open job(s) and let staff continue with a reason.
      if (r.duplicates) setDuplicates(r.duplicates);
      else setErrors(r.errors);
      return;
    }
    setDuplicates(null);
    if (areaReason.current && logOutsideArea && r.data.jobs.length) {
      // The reason is kept in each new order's history; a failure here never undoes the orders.
      await keyed(
        logOutsideArea,
        "EntryForm.logOutsideArea",
      )({
        jobIds: r.data.jobs.map((j) => j.id),
        pinCode: areaReason.current.pin,
        reason: areaReason.current.reason,
      }).catch(() => null);
    }
    // A changed choice is saved on the orders; the database skips any order already paid that
    // way, so a workspace default is never copied needlessly (DL-852).
    // It is one save for all the orders; if it is refused, the job sheet says so (review S1).
    let choiceSaved = true;
    if (advance !== null && setPaymentChoices && r.data.jobs.length) {
      const saved = await setPaymentChoices({
        jobIds: r.data.jobs.map((j) => j.id),
        isAdvance: advance,
      }).catch(() => null);
      choiceSaved = Boolean(saved?.ok);
    }
    // The advance goes on the first order: orders made together share one bill. If it is refused the
    // orders stay, and the job sheet says it is not recorded (DL-5707).
    let advanceSaved = true;
    if (canTakeAdvance && advAmount.trim() && takeAdvance && r.data.jobs[0]) {
      const saved = await takeAdvance
        .record({
          jobId: r.data.jobs[0].id,
          kind: "advance",
          modeId: advMode,
          amount: advAmount,
          requestKey: advKey,
        })
        .catch(() => null);
      advanceSaved = Boolean(saved?.ok);
    }
    // Urgent is one save for all the orders, right after them; if it is refused the job sheet says
    // so and it can be marked there (DL-1425).
    let urgentSaved = true;
    if (urgent && setUrgent && r.data.jobs.length) {
      const saved = await setUrgent({
        jobIds: r.data.jobs.map((j) => j.id),
        isUrgent: true,
        reason: null,
        requestKey: urgentKey,
      }).catch(() => null);
      urgentSaved = Boolean(saved?.ok);
    }
    // The location link sent during the entry now belongs to its orders; a point the customer
    // already gave goes on the address. If this fails, the order still saved: a new link can be
    // sent from the job sheet.
    if (kind === "location_link" && locateRequest && r.data.jobs.length)
      await postLocate("attach", {
        requestId: locateRequest,
        jobIds: r.data.jobs.map((j) => j.id),
      }).catch(() => null);
    const first = r.data.jobs[0];
    // "Referred by" is recorded on the first order once it exists (DL-1402). A refusal does not
    // undo the order: the job sheet says so and offers to add it there.
    let referralSaved = true;
    if (referral && referred && referrer && first) {
      const saved = await keyed(
        referral.record,
        "EntryForm.referral.record",
      )({
        jobId: first.id,
        kind: referrer.kind,
        referrerId: referrer.id,
      }).catch(() => null);
      referralSaved = Boolean(saved?.ok);
    }
    // The workspace's own details, the photos and the slot, on the orders that now exist.
    const missed = extras
      ? await saveExtras(
          extras,
          r.data.jobs.map((j) => ({ ...j, workspace_id: j.workspace_id ?? chosenWs[0]?.id })),
          chosenWs,
          { ...filled, slots },
        )
      : { kinds: [], jobId: null };
    // Anything refused after the orders saved (urgent, referral, payment choice) goes to the job
    // sheet, which says so for each (DL-863, DL-1425); otherwise a lead conversion returns to
    // where it came from.
    const notSaved = [
      urgentSaved ? "" : "&urgent=not_saved",
      referralSaved ? "" : "&referral=not_saved",
      choiceSaved ? "" : "&payment=not_saved",
      advanceSaved ? "" : "&advance=not_saved",
    ].join("");
    const missedNote = missed.kinds.length ? `&missed=${missed.kinds.join(",")}` : "";
    // With only details, photos or a slot missing, the order they are missing on opens.
    const openId = notSaved ? first?.id : missed.jobId;
    // A lead that could not be linked to its order (DL-603) is said there too.
    const from = r.data.next ? `&from=${encodeURIComponent(r.data.next)}` : "";
    if (openId)
      router.push(`/jobs/${openId}?created=${r.data.jobs.length}${notSaved}${missedNote}${from}`);
    else if (r.data.next) router.push(r.data.next);
    else if (first) router.push(`/jobs/${first.id}?created=${r.data.jobs.length}`);
    else setBusy(false);
  };
  const save = () => {
    setShowProblems(true);
    if (
      mobileProblem ||
      dateProblem ||
      callBackProblem ||
      deferWordsProblem ||
      fieldsWrong ||
      Object.keys(addrProblems).length ||
      nameMissing ||
      personMissing ||
      !kind ||
      linkProblem ||
      locateProblem ||
      advProblem ||
      !needs.trim() ||
      !chosen.length
    ) {
      setAttempt((n) => n + 1);
      return;
    }
    if (chosen.length > 1) setTripWarning(true);
    else void gate();
  };
  // Before saving: outside the served area asks for a reason (a warning, never a block).
  const gate = async () => {
    if (checkArea) {
      setBusy(true);
      const area = await checkArea({
        branchId,
        addressId: usingNewAddress ? null : addressId || null,
        pinCode: usingNewAddress ? address.pin_code : "",
      }).catch(() => null);
      setBusy(false);
      // A reason given for another pin code, branch or address no longer counts.
      if (
        areaReason.current &&
        !(area?.state === "outside" && area.pin === areaReason.current.pin)
      ) {
        areaReason.current = null;
      }
      if (area?.state === "outside" && area.pin && !areaReason.current) {
        setTripWarning(false);
        setOutside(area.pin);
        return;
      }
    }
    void send();
  };
  // Numbered steps like the approved prototype (DL-2123): the Location step shows only when an
  // address is needed, so "What is needed" is step 4 or 5.
  const whatStep = needsAddress ? 5 : 4;
  return (
    <div className="app-stack jobs-entry">
      <PageHeader title={t("jobs.entry.title")} breadcrumbs={[t("jobs.nav.group")]} />
      <form
        ref={form}
        // The form shows every problem itself; the browser's own check would stop at the first one.
        noValidate
        className="jobs-entry__form"
        onSubmit={(e) => {
          e.preventDefault();
          save();
        }}
      >
        <section className="jobs-panel jobs-panel--half" aria-labelledby="entry-who">
          <h2 id="entry-who" className="jobs-panel__title">
            <Step n={1} />
            <span>{t("jobs.entry.who")}</span>
          </h2>
          {numberPending ? null : (
            <MobileLookup
              value={mobile}
              onChange={setMobile}
              onFound={found}
              autoFocus
              error={showProblems && mobileProblem ? t(`jobs.errors.${mobileProblem}`) : undefined}
            />
          )}
          {card && !numberPending ? <ExistingCustomerCard card={card} /> : null}
          {card && !numberPending ? <OpenOrders customerId={card.id} /> : null}
          {card && !numberPending ? (
            <Field label={t("jobs.entry.whoFor")} hint={t("jobs.entry.whoForHint")}>
              <Segmented<string>
                label={t("jobs.entry.whoFor")}
                value={personChoice}
                onChange={setPersonChoice}
                options={[
                  { value: HOLDER, label: t("jobs.entry.holder", { name: card.name }) },
                  ...people.map((p) => ({
                    value: p.id,
                    label: p.relation ? `${p.name} · ${p.relation}` : p.name,
                  })),
                  { value: NEW_PERSON, label: t("jobs.entry.someoneElse") },
                ]}
              />
            </Field>
          ) : null}
          {card && !numberPending && personChoice === NEW_PERSON ? (
            <div className="cust-form-grid">
              <Field
                label={t("jobs.entry.personName")}
                required
                error={showProblems && personMissing ? t("jobs.errors.name_required") : undefined}
              >
                <Input
                  value={personName}
                  maxLength={120}
                  onChange={(e) => setPersonName(e.target.value)}
                />
              </Field>
              <Field
                label={t("jobs.entry.personRelation")}
                hint={t("jobs.entry.personRelationHint")}
              >
                <Input
                  value={personRelation}
                  maxLength={40}
                  onChange={(e) => setPersonRelation(e.target.value)}
                />
              </Field>
            </div>
          ) : null}
          {numberPending || !card ? (
            <Field
              label={t("jobs.entry.customerName")}
              required
              error={showProblems && nameMissing ? t("jobs.errors.name_required") : undefined}
            >
              <Input value={name} maxLength={120} onChange={(e) => setName(e.target.value)} />
            </Field>
          ) : null}
          {/* Rarely needed, so it sits under the number instead of before it. */}
          <Toggle
            checked={numberPending}
            onChange={(v) => {
              setNumberPending(v);
              if (v) found(null);
            }}
            label={t("jobs.entry.numberPending")}
            hint={t("jobs.entry.numberPendingHint")}
          />
        </section>

        <section className="jobs-panel jobs-panel--half" aria-labelledby="entry-where">
          <h2 id="entry-where" className="jobs-panel__title">
            <Step n={2} />
            <span>{t("jobs.entry.serviceTitle")}</span>
          </h2>
          {branches.length > 1 ? (
            <Field label={t("jobs.entry.branch")} required>
              <Select
                value={branchId}
                onChange={(e) => changeBranch(e.target.value)}
                options={branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          ) : null}
          <p className="jobs-muted">{t("jobs.entry.workspacesHint")}</p>
          <ToggleList
            showBulk={false}
            items={offered.map((w) => ({
              id: w.id,
              label: w.name,
              checked: chosen.includes(w.id),
            }))}
            onChange={(id, on) => setChosen((c) => (on ? [...c, id] : c.filter((x) => x !== id)))}
          />
          {showProblems && !chosen.length ? (
            <p className="jobs-field-error" role="alert">
              {t("jobs.errors.workspace_required")}
            </p>
          ) : null}
          {setPaymentChoices && chosenWs.length ? (
            <div className="jobs-entry__payment">
              <PaymentChoice value={isAdvance} onChange={setAdvance} />
              {mixedDefaults ? <p className="money-muted">{t("money.timing.mixed")}</p> : null}
              {canTakeAdvance ? (
                <AdvanceNow
                  modes={advModes}
                  modeId={advMode}
                  amount={advAmount}
                  onMode={setAdvMode}
                  onAmount={setAdvAmount}
                />
              ) : isAdvance === true && isLead && takeAdvance ? (
                <p className="money-muted">{t("money.timing.advanceAfterLead")}</p>
              ) : null}
            </div>
          ) : null}
          {setUrgent && chosenWs.length ? (
            <Toggle
              checked={urgent}
              onChange={setUrgentOn}
              label={t("deliveryOffers.entry.urgent")}
              hint={t("deliveryOffers.entry.urgentHint")}
            />
          ) : null}
          {chosenWs.some((w) => freeWs.includes(w.id)) ? (
            <p className="money-muted" role="status">
              {t("deliveryOffers.entry.freeDelivery", {
                workspaces: chosenWs
                  .filter((w) => freeWs.includes(w.id))
                  .map((w) => w.name)
                  .join(", "),
              })}
            </p>
          ) : null}
        </section>

        <section className="jobs-panel jobs-panel--half" aria-labelledby="entry-address">
          <h2 id="entry-address" className="jobs-panel__title">
            <Step n={3} />
            <span>{t("jobs.entry.addressTitle")}</span>
          </h2>
          {hasService ? (
            <Toggle
              checked={atHome}
              onChange={setAtHome}
              label={t("jobs.entry.atHome")}
              hint={t("jobs.entry.atHomeHint")}
            />
          ) : null}
          {card && card.addresses.length && !numberPending ? (
            <Field label={t("jobs.entry.address")}>
              <Select
                value={addressId}
                onChange={(e) => setAddressId(e.target.value)}
                options={[
                  ...card.addresses.map((a) => ({
                    value: a.id,
                    label: addressChoice(a),
                  })),
                  { value: "", label: t("jobs.entry.newAddress") },
                ]}
              />
            </Field>
          ) : null}
          {addressShown ? (
            <AddressFields
              value={address}
              onChange={setAddress}
              errors={showProblems ? addrProblems : {}}
              hideMapLink
            />
          ) : null}
          {!needsAddress ? <p className="jobs-muted">{t("jobs.entry.noAddressNeeded")}</p> : null}
        </section>

        {needsAddress ? (
          <section className="jobs-panel jobs-panel--half" aria-labelledby="entry-location">
            <h2 id="entry-location" className="jobs-panel__title">
              <Step n={4} />
              <span>{t("jobs.entry.locationTitle")}</span>
            </h2>
            <Field
              label={t("jobs.entry.locationKind")}
              required
              error={
                showProblems && !kind
                  ? t("jobs.entry.locationChoose", {
                      choices: new Intl.ListFormat("en-GB", { type: "disjunction" }).format(
                        locationKinds.map((k) => t(`jobs.locationKind.${k}`)),
                      ),
                    })
                  : undefined
              }
            >
              <Segmented<LocationKind>
                label={t("jobs.entry.locationKind")}
                value={kind ?? ("" as LocationKind)}
                onChange={setLocationKind}
                options={locationKinds.map((k) => ({
                  value: k,
                  label: t(`jobs.locationKind.${k}`),
                }))}
              />
            </Field>
            {kind === "map_link" && savedLink && !linkTyped ? (
              <p className="jobs-muted jobs-entry__link">
                {t("jobs.entry.locationSaved")} <span className="jobs-break">{savedLink}</span>
              </p>
            ) : null}
            {kind === "map_link" && !savedLink ? (
              <Field
                label={t("jobs.entry.locationLink")}
                required
                hint={isLead ? t("jobs.entry.locationLinkLead") : t("jobs.entry.locationLinkHint")}
                error={showProblems && linkProblem ? t(`jobs.errors.${linkProblem}`) : undefined}
              >
                <Input
                  value={locationLink}
                  type="url"
                  inputMode="url"
                  maxLength={2000}
                  onChange={(e) => setLocationLink(e.target.value)}
                />
              </Field>
            ) : null}
            {kind === "map_link" && !savedLink ? (
              <MapLinkButtons onPaste={(link) => setLocationLink(link)} />
            ) : null}
            {locate ? (
              <EntryLocation
                key={branchId}
                branchId={branchId}
                mobile={numberPending ? null : mobile.replace(/[^\d+]/g, "") || null}
                countryCode={locate.countryCode}
                showSender={kind === "location_link" && locate.on}
                typedLink={kind === "map_link" ? linkTyped || savedLink : savedLink}
                saved={
                  chosenAddress
                    ? { latitude: chosenAddress.latitude, longitude: chosenAddress.longitude }
                    : null
                }
                onRequest={setLocateRequest}
              />
            ) : null}
            {showProblems && locateProblem ? (
              <p className="locate-error" role="alert" data-save-problem>
                {t("locate.entry.sendFirst")}
              </p>
            ) : null}
            <p className="jobs-muted">
              {isLead ? t("jobs.entry.locationLockedLead") : t("jobs.entry.locationLocked")}
            </p>
          </section>
        ) : null}

        <section className="jobs-panel" aria-labelledby="entry-what">
          <h2 id="entry-what" className="jobs-panel__title">
            <Step n={whatStep} />
            <span>{t("jobs.entry.what")}</span>
          </h2>
          <Field
            label={t("jobs.entry.needs")}
            required
            hint={t("jobs.entry.needsHint")}
            error={showProblems && !needs.trim() ? t("jobs.errors.needs_required") : undefined}
          >
            <textarea
              className="cust-textarea"
              rows={2}
              maxLength={2000}
              value={needs}
              onChange={(e) => setNeeds(e.target.value)}
            />
          </Field>
          <div className="cust-form-grid jobs-entry__when">
            <Field
              label={t("jobs.entry.requestedOn")}
              hint={t("jobs.entry.requestedOnHint")}
              error={showProblems && dateProblem ? t("jobs.errors.date_invalid") : undefined}
            >
              <Input
                type="date"
                min={today}
                max={lastDay}
                value={requestedOn}
                onChange={(e) => {
                  setRequestedOn(e.target.value);
                  forgetSlots();
                }}
              />
            </Field>
            {allSlotted ? null : (
              <Field label={t("jobs.entry.window")} hint={t("jobs.entry.windowHint")}>
                <Input value={window_} maxLength={80} onChange={(e) => setWindow(e.target.value)} />
              </Field>
            )}
            <Field label={t("jobs.entry.source")}>
              <Select
                value={source}
                onChange={(e) => setSource(e.target.value)}
                options={ORDER_SOURCES.map((s) => ({ value: s, label: t(`jobs.source.${s}`) }))}
              />
            </Field>
          </div>
          <ClosedDayNote
            reason={closedReason(
              calendars?.find((c) => c.branchId === branchId),
              requestedOn,
            )}
            isoDate={requestedOn}
          />
          {extras
            ? slotted.map((w) => (
                <EntrySlot
                  key={w.id}
                  title={
                    chosenWs.length > 1
                      ? t("jobs.entry.slotFor", { workspace: w.name })
                      : t("jobs.entry.slot")
                  }
                  branchId={branchId}
                  workspaceId={w.id}
                  day={dateProblem ? "" : requestedOn}
                  value={filled.slots[w.id]}
                  load={extras.loadSlots}
                  onPick={(startsAt) =>
                    setFilled((f) => {
                      const next = { ...f.slots };
                      if (startsAt) next[w.id] = startsAt;
                      else delete next[w.id];
                      return { ...f, slots: next };
                    })
                  }
                />
              ))
            : null}
          {extras
            ? chosenWs.map((w) =>
                w.fields?.length ? (
                  <div key={w.id} role="group" aria-label={w.name} className="jobs-entry__own">
                    <h3 className="jobs-entry__own-title">
                      {t("jobs.entry.details", { workspace: w.name })}
                    </h3>
                    <div className="cust-form-grid">
                      {w.fields.map((f) => (
                        <EntryFieldBox
                          key={f.id}
                          field={f}
                          value={filled.values[f.id]}
                          file={filled.files[f.id]}
                          photoFits={room > 0}
                          showProblems={showProblems}
                          onChange={(value) =>
                            setFilled((x) => ({ ...x, values: { ...x.values, [f.id]: value } }))
                          }
                          onFile={(file) =>
                            setFilled((x) => {
                              const files = { ...x.files };
                              if (file) files[f.id] = file;
                              else delete files[f.id];
                              return { ...x, files };
                            })
                          }
                        />
                      ))}
                    </div>
                  </div>
                ) : null,
              )
            : null}
          {extras && chosenWs.length ? (
            <EntryPhotos
              photos={filled.photos}
              room={room}
              orders={chosenWs.length}
              onChange={(photos) => setFilled((f) => ({ ...f, photos }))}
            />
          ) : null}
          <Toggle
            checked={deferred}
            onChange={setDeferred}
            label={t("jobs.entry.deferred")}
            hint={t("jobs.entry.deferredHint")}
          />
          {deferred ? (
            <div className="cust-form-grid">
              <Field label={t("jobs.entry.deferReason")} required>
                <Select
                  value={deferReason}
                  onChange={(e) => setDeferReason(e.target.value)}
                  options={DEFER_REASONS.map((r) => ({ value: r, label: t(`jobs.defer.${r}`) }))}
                />
              </Field>
              <Field
                label={t("jobs.entry.callBackOn")}
                required
                error={showProblems && callBackProblem ? t("jobs.errors.defer_invalid") : undefined}
              >
                <Input
                  type="date"
                  min={today}
                  value={callBack}
                  onChange={(e) => setCallBack(e.target.value)}
                />
              </Field>
              <Field
                label={t("jobs.entry.deferText")}
                required={deferReason === "other"}
                error={
                  showProblems && deferWordsProblem
                    ? t("jobs.errors.defer_words_required")
                    : undefined
                }
              >
                <Input
                  value={deferText}
                  maxLength={300}
                  onChange={(e) => setDeferText(e.target.value)}
                />
              </Field>
              <Field label={t("jobs.entry.deferOffer")}>
                <Input
                  value={deferOffer}
                  maxLength={300}
                  onChange={(e) => setDeferOffer(e.target.value)}
                />
              </Field>
            </div>
          ) : null}
          {referral ? (
            <>
              <Toggle
                checked={referred}
                onChange={(on) => {
                  setReferred(on);
                  if (!on) setReferrer(null);
                }}
                label={t("referrals.job.title")}
                hint={t("referrals.picker.hint")}
              />
              {referred ? (
                <ReferredByPicker
                  countryCode={viewer.countryCode}
                  value={referrer}
                  onChange={setReferrer}
                  find={referral.find}
                />
              ) : null}
            </>
          ) : null}
        </section>

        <ErrorList errors={errors} />
        {duplicates ? (
          <DuplicateWarning
            duplicates={duplicates}
            busy={busy}
            onBack={() => setDuplicates(null)}
            onContinue={(reason) => void send(reason)}
          />
        ) : null}
        <div className="jobs-actions jobs-actions--end jobs-entry__actions">
          <Button variant="ghost" onClick={() => router.back()}>
            {t("jobs.common.cancel")}
          </Button>
          <ActionButton variant="primary" type="submit" busy={busy} doneLabel={false}>
            {t("jobs.entry.save")}
          </ActionButton>
        </div>
      </form>

      {tripWarning ? (
        <TripWarning
          count={chosen.length}
          onBack={() => setTripWarning(false)}
          onContinue={() => void gate()}
        />
      ) : null}
      {outside ? (
        <OutsideAreaWarning
          pin={outside}
          busy={busy}
          onBack={() => setOutside(null)}
          onContinue={(reason) => {
            areaReason.current = { pin: outside, reason };
            setOutside(null);
            void send();
          }}
        />
      ) : null}
    </div>
  );
}

/** More than one workspace makes one trip with one job each; Continue waits 5 seconds. */
function TripWarning({
  count,
  onBack,
  onContinue,
}: {
  count: number;
  onBack: () => void;
  onContinue: () => void;
}) {
  const [left, setLeft] = useState(TRIP_WARNING_SECONDS);
  useEffect(() => {
    if (left <= 0) return;
    const id = window.setTimeout(() => setLeft((n) => n - 1), 1000);
    return () => window.clearTimeout(id);
  }, [left]);
  return (
    <Dialog
      open
      title={t("jobs.entry.tripTitle")}
      description={t("jobs.entry.tripBody", { count })}
      onClose={onBack}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onBack}>
            {t("jobs.entry.tripBack")}
          </Button>
          <Button variant="primary" disabled={left > 0} onClick={onContinue}>
            {left > 0 ? t("jobs.entry.tripWait", { seconds: left }) : t("jobs.entry.tripContinue")}
          </Button>
        </div>
      }
    />
  );
}

/** The step number in front of a panel title. Decoration only: the title stays the heading's name. */
function Step({ n }: { n: number }) {
  return (
    <span className="jobs-step" aria-hidden="true">
      {n}
    </span>
  );
}
