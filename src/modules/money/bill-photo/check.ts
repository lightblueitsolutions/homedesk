/**
 * The bill photo check (DL-5740): compares the amount a person typed with the total printed on the
 * photo they attached. It runs in the person's own browser and is only a hint: nothing is refused,
 * paid or closed because of it, and anything short of certain is "could not read".
 */
export const BILL_PHOTO_LIMIT_MS = 12_000;

export type BillPhotoAnswer = "matches" | "differs" | "unread";
export type BillPhotoResult = {
  answer: BillPhotoAnswer;
  /** The total on the photo in rupees, when it was read for certain. */
  amount: number | null;
  /** The typed bill number is on the photo. A help for the person, never part of the answer. */
  numberSeen: boolean;
};

/** Reads a photo: the total in paise, or null when it is not certain. */
export type BillReader = (
  photo: Blob,
  typedNumber: string,
  signal: AbortSignal,
) => Promise<{ total: number | null; numberSeen: boolean }>;

const UNREAD: BillPhotoResult = { answer: "unread", amount: null, numberSeen: false };

// Loaded only when a photo is checked, so no other page carries the reader.
const browserReader: BillReader = async (photo, typedNumber, signal) =>
  (await import("./reader")).readBillPhoto(photo, typedNumber, signal);

export async function checkBillPhoto(
  photo: File,
  typed: { amount: number; number: string },
  reader: BillReader = browserReader,
): Promise<BillPhotoResult> {
  if (!photo.type.startsWith("image/")) return UNREAD;
  const stop = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const tooLong = new Promise<null>((resolve) => {
    timer = setTimeout(() => resolve(null), BILL_PHOTO_LIMIT_MS);
  });
  try {
    const read = await Promise.race([reader(photo, typed.number, stop.signal), tooLong]);
    if (!read) return UNREAD;
    if (read.total === null) return { ...UNREAD, numberSeen: read.numberSeen };
    return {
      answer: read.total === Math.round(typed.amount * 100) ? "matches" : "differs",
      amount: read.total / 100,
      numberSeen: read.numberSeen,
    };
  } catch {
    return UNREAD;
  } finally {
    clearTimeout(timer);
    stop.abort();
  }
}
