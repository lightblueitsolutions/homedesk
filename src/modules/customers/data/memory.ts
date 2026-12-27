import type { CustomersRepository } from "./repository";
import { coordsFromMapLink } from "../lib/mapLink";
import { isCompleteMobile, normalisePhone } from "../lib/phone";
import { precheckRow } from "../lib/csv";
import {
  CustomersError,
  type Address,
  type AddressInput,
  type Attachment,
  type BranchOption,
  type Customer,
  type CustomerFlag,
  type CustomerHistory,
  type FileRemoval,
  type OpenWorkAnswer,
  type CustomerListRow,
  type FlagType,
  type Note,
} from "../types";

/**
 * A neutral in-browser sample used by development and preview builds until the sign-in module
 * supplies the real database client. It follows the same rules as the database so the screens
 * behave the same; the database remains the real check.
 */
export interface MemoryStore {
  countryCode: string;
  label: string;
  staffId: string;
  branches: BranchOption[];
  flagTypes: FlagType[];
  customers: Customer[];
  addresses: Address[];
  notes: Note[];
  flags: CustomerFlag[];
  attachments: Attachment[];
  pincodes: Record<string, { latitude: number; longitude: number }>;
  files: Record<string, string>;
  /** Files still waiting to be deleted after a removal. */
  removals: FileRemoval[];
  /** Orders and leads that keep a removal waiting (DL-6048). */
  openWork: OpenWorkAnswer;
  /** Test switch: storage refuses deletions, so removals stay waiting. */
  storageDown?: boolean;
  /** What happened with a customer, per id; none unless a test sets it. */
  history: Record<string, CustomerHistory>;
  /** Directory extras (orders, points, member) per customer id; off unless a test sets them. */
  extras?: {
    pointsOn: boolean;
    membersOn: boolean;
    rows: Record<string, { orders: number; points: number; isMember: boolean }>;
  };
}

let seq = 0;
const id = () =>
  typeof crypto !== "undefined" && "randomUUID" in crypto
    ? crypto.randomUUID()
    : `00000000-0000-4000-8000-${String((seq += 1)).padStart(12, "0")}`;
const now = () => new Date().toISOString();

export function sampleCustomersStore(): MemoryStore {
  const b1 = "b0000000-0000-4000-8000-000000000001";
  const b2 = "b0000000-0000-4000-8000-000000000002";
  const ft = (n: number, name: string, tone: FlagType["tone"]): FlagType => ({
    id: `f0000000-0000-4000-8000-00000000000${n}`,
    name,
    tone,
    is_active: true,
    sort_order: n,
  });
  const c = (
    n: number,
    name: string,
    mobile: string,
    branch: string,
    daysAgo: number | null,
  ): Customer => ({
    id: `c0000000-0000-4000-8000-00000000000${n}`,
    name,
    mobile,
    alternate_phone: null,
    gender: "not_given",
    date_of_birth: null,
    preferred_branch_id: branch,
    source: "phone",
    status: "active",
    merged_into_customer_id: null,
    last_job_at: daysAgo === null ? null : new Date(Date.now() - daysAgo * 86400000).toISOString(),
    created_at: new Date(Date.now() - n * 3600000).toISOString(),
    created_by: null,
  });
  const customers = [
    c(1, "Sample Customer One", "+919811100001", b1, 2),
    c(2, "Sample Customer Two", "+919811100002", b1, 40),
    c(3, "Sample Customer Three", "+919811100003", b2, null),
  ];
  const addr = (cust: Customer, text: string, pin: string, link: string | null): Address => {
    const coords = coordsFromMapLink(link);
    return {
      id: id(),
      customer_id: cust.id,
      label: "home",
      label_text: null,
      address_text: text,
      map_link: link,
      landmark: null,
      pin_code: pin,
      latitude: coords?.latitude ?? 9.9764,
      longitude: coords?.longitude ?? 76.2893,
      location_source: coords ? "map_link" : "pincode_centre",
      is_default: true,
      deleted_at: null,
      erased_at: null,
      created_at: cust.created_at,
    };
  };
  return {
    countryCode: "+91",
    label: "Customer",
    staffId: "s0000000-0000-4000-8000-000000000001",
    branches: [
      { id: b1, name: "Main branch" },
      { id: b2, name: "Second branch" },
    ],
    flagTypes: [
      ft(1, "VIP", "brand"),
      ft(2, "Difficult address", "warn"),
      ft(3, "Call before visiting", "info"),
    ],
    customers,
    addresses: [
      addr(
        customers[0]!,
        "22 Rose Lane",
        "682020",
        "https://maps.google.com/?q=9.966210,76.299310",
      ),
      addr(customers[1]!, "5 Hill View Flats", "682024", null),
      addr(customers[2]!, "14 Market Road", "682016", null),
    ],
    notes: [
      {
        id: id(),
        customer_id: customers[0]!.id,
        body: "Prefers a call before the visit.",
        created_at: customers[0]!.created_at,
        created_by: null,
        deleted_at: null,
        erased_at: null,
      },
    ],
    flags: [
      {
        id: id(),
        customer_id: customers[0]!.id,
        flag_type_id: "f0000000-0000-4000-8000-000000000001",
        created_at: customers[0]!.created_at,
        removed_at: null,
        remove_reason: null,
      },
    ],
    attachments: [],
    pincodes: {
      "682016": { latitude: 9.9764, longitude: 76.2893 },
      "682020": { latitude: 9.9681, longitude: 76.3187 },
      "682024": { latitude: 10.0281, longitude: 76.3086 },
    },
    files: {},
    removals: [],
    openWork: { work: [], not_shown: 0 },
    history: {},
  };
}

const err = (message: string, code: string, hint: string | null = null) =>
  new CustomersError(message, code, hint);

export function createMemoryCustomersRepository(s: MemoryStore): CustomersRepository {
  const norm = (m: string | null | undefined) => normalisePhone(m, s.countryCode);
  const customer = (cid: string) => {
    const c = s.customers.find((x) => x.id === cid);
    if (!c) throw err("Customer not found.", "P0002");
    return c;
  };
  const active = (cid: string) => {
    const c = customer(cid);
    if (c.status !== "active")
      throw err("This customer was merged or removed and can no longer be changed.", "42501");
    return c;
  };
  const resolve = (cid: string) => {
    let c = customer(cid);
    for (let i = 0; i < 20 && c.merged_into_customer_id; i += 1)
      c = customer(c.merged_into_customer_id);
    return c;
  };
  const chips = (cid: string) =>
    s.flags
      .filter((f) => f.customer_id === cid && !f.removed_at)
      .map((f) => ({ f, t: s.flagTypes.find((t) => t.id === f.flag_type_id)! }))
      .sort((a, b) => a.t.sort_order - b.t.sort_order)
      .map(({ f, t }) => ({ id: f.id, flag_type_id: t.id, name: t.name, tone: t.tone }));
  const locate = (a: Address) => {
    const c = coordsFromMapLink(a.map_link);
    const pc = a.pin_code ? s.pincodes[a.pin_code] : undefined;
    if (c) Object.assign(a, c, { location_source: "map_link" });
    else if (a.map_link && a.latitude != null) a.location_source = "map_link";
    else if (pc) Object.assign(a, pc, { location_source: "pincode_centre" });
    else Object.assign(a, { latitude: null, longitude: null, location_source: null });
  };
  const setDefault = (a: Address) => {
    if (a.is_default)
      s.addresses.forEach(
        (o) => o.customer_id === a.customer_id && o.id !== a.id && (o.is_default = false),
      );
  };
  const refCounts = (cid: string) => ({
    customer_addresses: s.addresses.filter((a) => a.customer_id === cid).length,
    customer_notes: s.notes.filter((n) => n.customer_id === cid).length,
    customer_flags: s.flags.filter((f) => f.customer_id === cid).length,
    attachments: s.attachments.filter((a) => a.customer_id === cid).length,
  });
  const needReason = (r: string) => {
    if (r.trim().length < 3) throw err("Give a reason (at least 3 characters).", "23514");
  };
  const addAddressTo = (cid: string, input: Parameters<CustomersRepository["addAddress"]>[1]) => {
    active(cid);
    const a: Address = {
      id: id(),
      customer_id: cid,
      label: input.label,
      label_text: input.label_text ?? null,
      ...memoryParts(input),
      map_link: input.map_link?.trim() || null,
      landmark: input.landmark?.trim() || null,
      pin_code: input.pin_code || null,
      latitude: input.latitude ?? null,
      longitude: input.longitude ?? null,
      location_source: null,
      is_default:
        Boolean(input.is_default) ||
        !s.addresses.some((o) => o.customer_id === cid && o.is_default),
      deleted_at: null,
      erased_at: null,
      created_at: now(),
    };
    if (a.pin_code !== null && !/^[0-9A-Z][0-9A-Z -]{1,9}$/.test(a.pin_code))
      throw err("Give a postal code in this country's form.", "23514");
    locate(a);
    setDefault(a);
    s.addresses.push(a);
    return a;
  };

  return {
    async find(p) {
      const q = (p.query ?? "").trim();
      const phone = q !== "" && /^[+0-9 ()-]+$/.test(q);
      // Like find_customers: the number as a +country number, the PIN code as typed (DL-2641).
      const typed = phone ? q.replace(/\D/g, "") : "";
      const digits = phone ? (norm(q) ?? "") : "";
      if (phone && typed.length < 3) return [];
      if (!phone && q && q.length < 2) return [];
      const days = (d: number) => Date.now() - d * 86400000;
      const rows = s.customers.filter((c) => {
        if (c.status === "anonymised") return false;
        if (phone) {
          const pinMatch =
            typed.length === 6 &&
            s.addresses.some(
              (a) =>
                a.customer_id === c.id && a.pin_code === typed && !a.deleted_at && !a.erased_at,
            );
          if (!c.mobile?.startsWith(digits) && !c.alternate_phone?.startsWith(digits) && !pinMatch)
            return false;
        } else if (q && !c.name.toLowerCase().includes(q.toLowerCase())) return false;
        if (p.branchId && c.preferred_branch_id !== p.branchId) return false;
        if (
          p.flagTypeId &&
          !s.flags.some(
            (f) => f.customer_id === c.id && f.flag_type_id === p.flagTypeId && !f.removed_at,
          )
        )
          return false;
        const lj = c.last_job_at ? Date.parse(c.last_job_at) : null;
        switch (p.lastJob ?? "any") {
          case "7d":
            return lj !== null && lj >= days(7);
          case "30d":
            return lj !== null && lj >= days(30);
          case "90d":
            return lj !== null && lj >= days(90);
          case "over_90d":
            return lj !== null && lj < days(90);
          case "never":
            return lj === null;
          default:
            return true;
        }
      });
      const sort = p.sort ?? "recent";
      rows.sort((a, b) => {
        if ((a.status === "active") !== (b.status === "active"))
          return a.status === "active" ? -1 : 1;
        if (sort === "name") return a.name.localeCompare(b.name);
        if (sort === "last_job") return (b.last_job_at ?? "").localeCompare(a.last_job_at ?? "");
        return b.created_at.localeCompare(a.created_at);
      });
      const page = rows.slice(p.offset ?? 0, (p.offset ?? 0) + (p.limit ?? 50));
      return page.map<CustomerListRow>((c) => {
        const d = s.addresses.find((a) => a.customer_id === c.id && a.is_default);
        return {
          id: c.id,
          name: c.name,
          mobile: c.mobile,
          alternate_phone: c.alternate_phone,
          status: c.status,
          merged_into_customer_id: c.merged_into_customer_id,
          preferred_branch_id: c.preferred_branch_id,
          last_job_at: c.last_job_at,
          created_at: c.created_at,
          default_address: d?.address_text ?? null,
          default_pin_code: d?.pin_code ?? null,
          flags: chips(c.id),
          total_count: rows.length,
        };
      });
    },
    async listExtras(ids) {
      const e = s.extras;
      return {
        points_on: !!e?.pointsOn,
        members_on: !!e?.membersOn,
        rows: ids.map((cid) => {
          const r = e?.rows[cid];
          return {
            id: cid,
            orders: r?.orders ?? 0,
            points: e?.pointsOn ? (r?.points ?? 0) : null,
            is_member: e?.membersOn ? !!r?.isMember : null,
          };
        }),
      };
    },
    async byMobile(mobile) {
      const m = norm(mobile);
      const found = m ? s.customers.find((c) => c.mobile === m) : undefined;
      if (!found) return null;
      const c = resolve(found.id);
      return {
        id: c.id,
        name: c.name,
        mobile: c.mobile,
        alternate_phone: c.alternate_phone,
        status: c.status,
        last_job_at: c.last_job_at,
        preferred_branch_id: c.preferred_branch_id,
        found_through_merged_id: found.id !== c.id ? found.id : null,
        flags: chips(c.id),
        addresses: s.addresses
          .filter((a) => a.customer_id === c.id && !a.deleted_at && !a.erased_at)
          .sort((a, b) => Number(b.is_default) - Number(a.is_default)),
      };
    },
    async history(cid, limit) {
      const h = s.history[cid];
      if (!h) return null;
      const cut = <T extends { rows: unknown[] }>(x: T): T => ({
        ...x,
        rows: x.rows.slice(0, limit),
      });
      return {
        ...h,
        orders: cut(h.orders),
        payments: cut(h.payments),
        ratings: h.ratings && cut(h.ratings),
        changes: cut(h.changes),
      };
    },
    async get(cid) {
      const c = s.customers.find((x) => x.id === cid);
      if (!c) return null;
      return {
        customer: { ...c },
        addresses: s.addresses.filter((a) => a.customer_id === cid).map((a) => ({ ...a })),
        notes: s.notes
          .filter((n) => n.customer_id === cid)
          .map((n) => ({ ...n }))
          .reverse(),
        flags: s.flags.filter((f) => f.customer_id === cid).map((f) => ({ ...f })),
        attachments: s.attachments.filter((a) => a.customer_id === cid).map((a) => ({ ...a })),
      };
    },
    async create(input) {
      const m = norm(input.mobile);
      if (m) {
        const existing = s.customers.find((c) => c.mobile === m);
        if (existing) return { id: resolve(existing.id).id, isExisting: true };
        if (!isCompleteMobile(m, s.countryCode)) throw err("Enter a valid mobile number.", "23514");
      }
      if (!input.name.trim()) throw err("Name is required.", "23514");
      const c: Customer = {
        id: id(),
        name: input.name.trim().replace(/\s+/g, " "),
        mobile: m,
        alternate_phone: norm(input.alternate_phone),
        gender: input.gender ?? "not_given",
        date_of_birth: input.date_of_birth ?? null,
        preferred_branch_id: input.preferred_branch_id ?? null,
        source: input.source,
        status: "active",
        merged_into_customer_id: null,
        last_job_at: null,
        created_at: now(),
        created_by: s.staffId,
      };
      s.customers.push(c);
      if (input.address?.address_line1?.trim() || input.address?.address_text?.trim())
        addAddressTo(c.id, { ...input.address, is_default: true });
      return { id: c.id, isExisting: false };
    },
    async update(cid, patch) {
      const c = active(cid);
      Object.assign(
        c,
        patch,
        patch.alternate_phone !== undefined ? { alternate_phone: norm(patch.alternate_phone) } : {},
      );
    },
    async addAddress(cid, input) {
      return { ...addAddressTo(cid, input) };
    },
    async updateAddress(aid, patch) {
      const a = s.addresses.find((x) => x.id === aid)!;
      active(a.customer_id);
      if (a.deleted_at || a.erased_at) throw err("A deleted address cannot be changed.", "42501");
      Object.assign(
        a,
        patch,
        patch.address_line1 !== undefined ? memoryParts({ ...a, ...patch }) : {},
      );
      locate(a);
      setDefault(a);
    },
    async deleteAddress(aid, reason) {
      needReason(reason);
      const a = s.addresses.find((x) => x.id === aid)!;
      active(a.customer_id);
      Object.assign(a, { deleted_at: now(), is_default: false });
    },
    async addNote(cid, body) {
      active(cid);
      if (!body.trim()) throw err("Write a note first.", "23514");
      const n: Note = {
        id: id(),
        customer_id: cid,
        body: body.trim(),
        created_at: now(),
        created_by: s.staffId,
        deleted_at: null,
        erased_at: null,
      };
      s.notes.push(n);
      return { ...n };
    },
    async editNote(nid, body) {
      const n = s.notes.find((x) => x.id === nid)!;
      active(n.customer_id);
      if (n.created_by !== s.staffId || Date.parse(n.created_at) < Date.now() - 86400000)
        throw err("Only the author can edit a note, within 24 hours.", "42501");
      n.body = body.trim();
    },
    async deleteNote(nid, reason) {
      needReason(reason);
      const n = s.notes.find((x) => x.id === nid)!;
      active(n.customer_id);
      n.deleted_at = now();
    },
    async addFlag(cid, flagTypeId) {
      active(cid);
      if (
        s.flags.some((f) => f.customer_id === cid && f.flag_type_id === flagTypeId && !f.removed_at)
      )
        throw err("This flag is already on.", "23505");
      s.flags.push({
        id: id(),
        customer_id: cid,
        flag_type_id: flagTypeId,
        created_at: now(),
        removed_at: null,
        remove_reason: null,
      });
    },
    async removeFlag(fid, reason) {
      needReason(reason);
      const f = s.flags.find((x) => x.id === fid)!;
      active(f.customer_id);
      Object.assign(f, { removed_at: now(), remove_reason: reason.trim() });
    },
    async addPhoto(cid, file) {
      active(cid);
      if (file.size > 5 * 1024 * 1024) throw err("A file can be at most 5 MB.", "23514");
      const a: Attachment = {
        id: id(),
        customer_id: cid,
        file_name: file.name,
        mime_type: file.type,
        size_bytes: file.size,
        storage_path: `sample/customers/${cid}/${id()}.${file.type.split("/")[1] ?? "bin"}`,
        created_at: now(),
        created_by: s.staffId,
        deleted_at: null,
        erased_at: null,
      };
      s.attachments.push(a);
      if (typeof URL !== "undefined" && "createObjectURL" in URL)
        s.files[a.id] = URL.createObjectURL(file);
      return { ...a };
    },
    async deletePhoto(aid, reason) {
      needReason(reason);
      const a = s.attachments.find((x) => x.id === aid)!;
      a.deleted_at = now();
    },
    async photoUrl(a) {
      return s.files[a.id] ?? null;
    },
    async flagTypes() {
      return s.flagTypes.map((f) => ({ ...f })).sort((a, b) => a.sort_order - b.sort_order);
    },
    async saveFlagType(input) {
      const name = input.name.trim();
      if (!name) throw err("Enter a name.", "23514");
      if (s.flagTypes.some((f) => f.name.toLowerCase() === name.toLowerCase() && f.id !== input.id))
        throw err("A flag with this name exists.", "23505");
      const existing = input.id ? s.flagTypes.find((f) => f.id === input.id) : undefined;
      if (existing) Object.assign(existing, input, { name });
      else
        s.flagTypes.push({
          id: id(),
          tone: "warn",
          is_active: true,
          sort_order: s.flagTypes.length + 1,
          ...input,
          name,
        });
    },
    async branches() {
      return s.branches.map((b) => ({ ...b }));
    },
    async changeMobile(cid, newMobile, reason) {
      needReason(reason);
      const c = active(cid);
      const m = norm(newMobile);
      if (!m || !/^[0-9]{6,15}$/.test(m)) throw err("Enter a valid mobile number.", "23514");
      if (m === c.mobile) throw err("This is already the customer's mobile.", "23514");
      const other = s.customers.find((x) => x.mobile === m);
      if (other)
        throw err("This mobile belongs to another customer.", "23505", resolve(other.id).id);
      c.mobile = m;
    },
    async mergePreview(keepId, mergeId) {
      active(keepId);
      active(mergeId);
      if (keepId === mergeId) throw err("Pick two different records.", "23514");
      return { moves: refCounts(mergeId), kept_has: refCounts(keepId) };
    },
    async merge(keepId, mergeId, reason) {
      needReason(reason);
      const keep = active(keepId);
      const other = active(mergeId);
      if (keepId === mergeId) throw err("Pick two different records.", "23514");
      const moved = refCounts(mergeId);
      s.flags
        .filter((f) => f.customer_id === mergeId && !f.removed_at)
        .forEach((f) => {
          if (
            s.flags.some(
              (k) => k.customer_id === keepId && k.flag_type_id === f.flag_type_id && !k.removed_at,
            )
          )
            Object.assign(f, { removed_at: now(), remove_reason: "Merged into another record" });
        });
      // The kept record's default address stays the default.
      s.addresses.forEach((a) => a.customer_id === mergeId && (a.is_default = false));
      for (const list of [s.addresses, s.notes, s.flags, s.attachments] as Array<
        Array<{ customer_id: string }>
      >)
        list.forEach((r) => r.customer_id === mergeId && (r.customer_id = keepId));
      s.customers.forEach(
        (c) => c.merged_into_customer_id === mergeId && (c.merged_into_customer_id = keepId),
      );
      if ((other.last_job_at ?? "") > (keep.last_job_at ?? ""))
        keep.last_job_at = other.last_job_at;
      Object.assign(other, { status: "merged", merged_into_customer_id: keepId });
      return moved;
    },
    async openWork() {
      return structuredClone(s.openWork);
    },
    async anonymise(cid, reason, confirm) {
      if (confirm !== "REMOVE") throw err("Type REMOVE to confirm.", "23514");
      needReason(reason);
      active(cid);
      if (s.openWork.work.length + s.openWork.not_shown)
        throw err("There is still open work.", "23514");
      const ids = s.customers
        .filter((c) => c.id === cid || c.merged_into_customer_id === cid)
        .map((c) => c.id);
      s.addresses.forEach(
        (a) =>
          ids.includes(a.customer_id) &&
          Object.assign(a, {
            address_text: "Removed",
            label_text: null,
            map_link: null,
            landmark: null,
            pin_code: null,
            latitude: null,
            longitude: null,
            location_source: null,
            is_default: false,
            erased_at: now(),
          }),
      );
      s.notes.forEach(
        (n) => ids.includes(n.customer_id) && Object.assign(n, { body: "", erased_at: now() }),
      );
      s.attachments.forEach((a) => {
        if (!ids.includes(a.customer_id) || a.erased_at) return;
        Object.assign(a, { file_name: null, erased_at: now() });
        if (s.storageDown)
          s.removals.push({
            id: id(),
            customer_id: a.customer_id,
            status: "pending",
            attempts: 1,
            last_error: "Storage did not answer.",
            last_attempt_at: now(),
          });
        else delete s.files[a.id];
      });
      s.customers.forEach((c) => {
        if (!ids.includes(c.id)) return;
        Object.assign(c, {
          name: `Removed ${s.label}`,
          mobile: null,
          alternate_phone: null,
          date_of_birth: null,
          gender: "not_given",
        });
        if (c.id === cid) c.status = "anonymised";
      });
    },
    async fileRemovals(cid) {
      const ids = new Set(
        s.customers
          .filter((c) => c.id === cid || c.merged_into_customer_id === cid)
          .map((c) => c.id),
      );
      return s.removals.filter((r) => ids.has(r.customer_id)).map((r) => ({ ...r }));
    },
    async retryFileRemovals(cid) {
      const ids = new Set(
        s.customers
          .filter((c) => c.id === cid || c.merged_into_customer_id === cid)
          .map((c) => c.id),
      );
      if (!s.storageDown) s.removals = s.removals.filter((r) => !ids.has(r.customer_id));
      else
        s.removals.forEach((r) => {
          if (!ids.has(r.customer_id)) return;
          r.attempts += 1;
          r.last_attempt_at = now();
          if (r.attempts >= 5) r.status = "failed";
        });
      return this.fileRemovals(cid);
    },
    async importRows(rows, dryRun, branchId) {
      if (rows.length > 5000) throw err("A file can have at most 5,000 rows.", "22023");
      let created = 0;
      let updated = 0;
      const errors: Array<{ line: number; message: string }> = [];
      const seen = new Set<string>();
      const snapshot = dryRun ? JSON.stringify(s) : null;
      for (const r of rows) {
        const problem = precheckRow(r, s.countryCode);
        const m = norm(r.mobile) ?? "";
        const flagIds = (r.flags ?? "")
          .split(";")
          .map((x) => x.trim())
          .filter(Boolean)
          .map(
            (n) =>
              s.flagTypes.find((f) => f.is_active && f.name.toLowerCase() === n.toLowerCase())
                ?.id ?? `!${n}`,
          );
        const unknown = flagIds.find((f) => f.startsWith("!"));
        const message = problem
          ? problem
          : seen.has(m)
            ? "duplicateInFile"
            : unknown
              ? `unknownFlag:${unknown.slice(1)}`
              : null;
        if (message) {
          errors.push({ line: r.line, message });
          continue;
        }
        seen.add(m);
        const existing = s.customers.find((c) => c.mobile === m);
        let cid: string;
        if (existing) {
          const c = resolve(existing.id);
          cid = c.id;
          if (!c.alternate_phone && r.alternate_phone) c.alternate_phone = norm(r.alternate_phone);
          if (
            r.address &&
            !s.addresses.some((a) => a.customer_id === cid && !a.deleted_at && !a.erased_at)
          )
            addAddressTo(cid, {
              label: "home",
              address_text: r.address,
              pin_code: r.pin_code!,
              map_link: r.map_link,
            });
          updated += 1;
        } else {
          cid = (
            await this.create({
              mobile: m,
              name: r.name,
              source: "import",
              preferred_branch_id: branchId,
              alternate_phone: r.alternate_phone,
            })
          ).id;
          if (r.address)
            addAddressTo(cid, {
              label: "home",
              address_text: r.address,
              pin_code: r.pin_code!,
              map_link: r.map_link,
            });
          if (r.notes)
            s.notes.push({
              id: id(),
              customer_id: cid,
              body: r.notes,
              created_at: now(),
              created_by: s.staffId,
              deleted_at: null,
              erased_at: null,
            });
          created += 1;
        }
        for (const f of flagIds)
          if (!s.flags.some((x) => x.customer_id === cid && x.flag_type_id === f && !x.removed_at))
            s.flags.push({
              id: id(),
              customer_id: cid,
              flag_type_id: f,
              created_at: now(),
              removed_at: null,
              remove_reason: null,
            });
      }
      if (snapshot) Object.assign(s, JSON.parse(snapshot));
      return { new: created, updated, errors, dry_run: dryRun };
    },
  };
}

/**
 * The address's one line as the database writes it (app.address_compose): from the parts when the
 * form sent them, else the older one line as line 1. The state code stands for its name here.
 */
function memoryParts(input: {
  [K in keyof AddressInput]?: AddressInput[K] | null;
}): Pick<
  Address,
  | "address_text"
  | "address_line1"
  | "address_line2"
  | "address_line3"
  | "city"
  | "state_code"
  | "country_code"
> {
  const line1 = input.address_line1?.trim();
  if (!line1) {
    const text = (input.address_text ?? "").trim();
    return {
      address_text: text,
      address_line1: text,
      address_line2: null,
      address_line3: null,
      city: null,
      state_code: null,
      country_code: input.country_code ?? null,
    };
  }
  const parts = {
    address_line1: line1,
    address_line2: input.address_line2?.trim() || null,
    address_line3: input.address_line3?.trim() || null,
    city: input.city?.trim() || null,
    state_code: input.state_code?.trim() || null,
    country_code: input.country_code?.trim() || null,
  };
  return {
    ...parts,
    address_text: [
      parts.address_line1,
      parts.address_line2,
      parts.address_line3,
      parts.city,
      parts.state_code,
    ]
      .filter(Boolean)
      .join(", "),
  };
}
