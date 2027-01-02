// What a new entry carries besides the request itself (DL-5918): the workspace's own details, up to
// five photos and a time slot. The orders are saved first; these follow, each through the same
// checked door the order page uses. Whatever is refused never undoes the order: the order page
// says what is missing, and it is added there.
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import type { BookingResult, FreeSlot } from "@/modules/booking/model";
import {
  ORDER_PHOTO_MAX,
  ORDER_PHOTO_MB,
  ORDER_PHOTO_TYPES,
  metaOf,
  savePhotoDetail,
  uploadDirect,
  type FileMeta,
  type TicketResult,
} from "./direct-upload";
import type { JobsErrorKey, JobsResult, SheetField, WorkspaceOption } from "./model";

/** One of the company's own details as the new entry asks it. */
export type EntryField = Pick<SheetField, "id" | "label" | "type" | "options">;

export interface EntryExtraActions {
  setValue: WithKey<
    (input: {
      jobId: string;
      fieldId: string;
      value: string | number | boolean;
      reason: null;
    }) => Promise<JobsResult>
  >;
  prepareUpload: WithKey<(meta: FileMeta) => Promise<TicketResult<JobsErrorKey>>>;
  abandonUpload: WithKey<(attachmentId: string) => Promise<unknown>>;
  loadSlots: (
    branchId: string,
    workspaceId: string,
    day: string,
  ) => Promise<Array<FreeSlot & { free: number }> | null>;
  bookSlot: WithKey<(jobId: string, startsAt: string) => Promise<BookingResult<unknown>>>;
}

/** What was filled in: details by field, photo details by field, photos, slots by workspace. */
export interface EntryExtras {
  values: Record<string, string | boolean>;
  files: Record<string, File>;
  photos: File[];
  slots: Record<string, string>;
}

/** What `saveExtras` puts on the orders; the form itself adds the location link and the area reason. */
const EXTRA_KINDS = ["details", "photos", "slot"] as const;
export const MISSED_KINDS = [...EXTRA_KINDS, "location", "area"] as const;
export type MissedKind = (typeof MISSED_KINDS)[number];

/** The kinds named in the address of the order page, unknown words left out. */
export const missedKinds = (text: string | undefined): MissedKind[] => {
  const words = (text ?? "").split(",");
  return MISSED_KINDS.filter((k) => words.includes(k));
};

/** The lead or follow-up call an order was made from and could not be linked to: only its own page. */
export const unlinkedFrom = (path: string | undefined): string | null =>
  path &&
  /^\/(leads|follow-ups)\/[0-9a-f-]{36}\?unlinked=[a-z_]{1,60}&job=[0-9a-f-]{36}$/.test(path)
    ? path
    : null;

/** A money detail is zero or more, with two decimals at most; the database checks the same. */
export const fieldProblem = (field: EntryField, value: string | boolean | undefined): boolean =>
  field.type === "money" &&
  typeof value === "string" &&
  value !== "" &&
  !/^\d+(\.\d{1,2})?$/.test(value);

/** Why a chosen file cannot be an order photo, or null. */
export const photoProblem = (file: File): "tooBig" | "notPhoto" | null =>
  !ORDER_PHOTO_TYPES.includes(file.type)
    ? "notPhoto"
    : file.size > ORDER_PHOTO_MB * 1024 * 1024
      ? "tooBig"
      : null;

/** How many more photos fit: an order holds five, its photo details included. */
export const photoRoom = (chosen: WorkspaceOption[], extras: EntryExtras): number => {
  const details = chosen.map(
    (w) => (w.fields ?? []).filter((f) => f.type === "photo" && extras.files[f.id]).length,
  );
  return ORDER_PHOTO_MAX - extras.photos.length - Math.max(0, ...details);
};

const settled = async (saves: Array<() => Promise<{ ok: boolean }>>) => {
  let ok = true;
  // One after the other: an order counts its photos, and a phone line is thin.
  for (const save of saves) {
    const r = await save().catch(() => null);
    if (!r?.ok) ok = false;
  }
  return ok;
};

/**
 * Saves the extras on the orders just made. The photos go on every order of a trip, because each
 * workspace works from its own order. Answers what is missing and the first order it is missing on.
 */
export async function saveExtras(
  actions: EntryExtraActions,
  jobs: Array<{ id: string; workspace_id?: string }>,
  workspaces: WorkspaceOption[],
  extras: EntryExtras,
): Promise<{ kinds: MissedKind[]; jobId: string | null }> {
  const perJob = await Promise.all(
    jobs.map(async (job) => {
      const ws = workspaces.find((w) => w.id === job.workspace_id);
      const fields = ws?.fields ?? [];
      const values = fields.flatMap((f) => {
        const typed = extras.values[f.id];
        const value = typeof typed === "string" ? typed.trim() : typed;
        if (value === undefined || value === "") return [];
        const stored = f.type === "number" || f.type === "money" ? Number(value) : value;
        return [
          () =>
            keyed(
              actions.setValue,
              "EntryExtras.saveExtras.setValue",
            )({
              jobId: job.id,
              fieldId: f.id,
              value: stored,
              reason: null,
            }),
        ];
      });
      const photoDetails = fields.flatMap((f) => {
        const file = f.type === "photo" ? extras.files[f.id] : undefined;
        return file
          ? [
              () =>
                savePhotoDetail(
                  {
                    prepareUpload: actions.prepareUpload,
                    abandonUpload: actions.abandonUpload,
                    setValue: actions.setValue,
                  },
                  job.id,
                  f.id,
                  file,
                ),
            ]
          : [];
      });
      const photos = extras.photos.map(
        (file) => () =>
          uploadDirect(
            actions.prepareUpload,
            actions.abandonUpload,
            metaOf(job.id, file, "job_photo"),
            file,
          ),
      );
      const startsAt = ws ? extras.slots[ws.id] : undefined;
      // The slot first: somebody else may be after the same one.
      const slot = startsAt
        ? await settled([
            () => keyed(actions.bookSlot, "EntryExtras.saveExtras.bookSlot")(job.id, startsAt),
          ])
        : true;
      const details = await settled([...values, ...photoDetails]);
      const pictures = await settled(photos);
      return { id: job.id, details, photos: pictures, slot };
    }),
  );
  return {
    kinds: EXTRA_KINDS.filter((k) => perJob.some((j) => !j[k])),
    jobId: perJob.find((j) => EXTRA_KINDS.some((k) => !j[k]))?.id ?? null,
  };
}
