import { createWorker, OEM, PSM, type Page, type Worker } from "tesseract.js";
import { decideTotal, isProven, numberSeen, parseBill, toPaise, type Word } from "./parse";
import { enlarge, readyToRead } from "./photo";

/**
 * Reads a bill photo in the person's own browser with Tesseract (docs/bill-photo-check.md). Its
 * three files come from HomeDesk's own address (public/bill-reader) and are asked for only here;
 * no photo is sent anywhere to be read. Imported only through ./check, which sets the time limit.
 */
const FILES = "/bill-reader/7.0.0";

/** An opening that has not finished after this long is given up on and started again. */
const OPENING_LIMIT_MS = 60_000;

/** The reader holds a lot of memory, so a phone gets it back after a while without a photo. */
export const READER_IDLE_MS = 60_000;
let idle: ReturnType<typeof setTimeout> | undefined;

let shared: { reader: Promise<Worker>; isOpen: boolean; since: number } | null = null;
let queue: Promise<unknown> = Promise.resolve();

function openReader(): Promise<Worker> {
  if (shared && !shared.isOpen && Date.now() - shared.since > OPENING_LIMIT_MS) shared = null;
  if (shared) return shared.reader;
  const reader = new Promise<Worker>((resolve, reject) => {
    // A missing file is told only to errorHandler; the library's own promise would wait for ever.
    createWorker("eng", OEM.LSTM_ONLY, {
      workerPath: `${FILES}/worker.min.js`,
      corePath: `${FILES}/tesseract-core-simd-lstm.wasm.js`,
      langPath: FILES,
      // A worker from our own address, not one built from text in the page.
      workerBlobURL: false,
      gzip: true,
      // The browser's own file cache keeps them; nothing is written to this site's storage.
      cacheMethod: "none",
      errorHandler: reject,
    }).then(resolve, reject);
  });
  const mine = { reader, isOpen: false, since: Date.now() };
  shared = mine;
  reader.then(
    () => {
      mine.isOpen = true;
    },
    () => {
      if (shared === mine) shared = null; // The next photo may try again.
    },
  );
  return reader;
}

async function closeReader(): Promise<void> {
  const open = shared;
  shared = null;
  await (await open?.reader.catch(() => null))?.terminate();
}

const wordsOf = (page: Page): Word[] =>
  (page.blocks ?? []).flatMap((block) =>
    block.paragraphs.flatMap((paragraph) =>
      paragraph.lines.flatMap((line) => line.words.map(({ text, bbox }) => ({ text, ...bbox }))),
    ),
  );

/** The total in paise when it is certain, otherwise null; and whether the typed number is there. */
export async function readBillPhoto(
  photo: Blob,
  typedNumber: string,
  signal: AbortSignal,
): Promise<{ total: number | null; numberSeen: boolean; why: string }> {
  // One photo at a time: the reader keeps its settings between looks.
  clearTimeout(idle);
  const turn = queue.then(() => look(photo, typedNumber, signal));
  const mine = turn
    .catch(() => {})
    .then(() => {
      // Only the last photo in the queue starts the wait.
      if (queue === mine) idle = setTimeout(() => void closeReader(), READER_IDLE_MS);
    });
  queue = mine;
  return turn;
}

/** The same promise, given up on as soon as the time limit passes: a stopped reader never answers. */
function untilStopped<T>(work: Promise<T>, signal: AbortSignal): Promise<T> {
  return new Promise((resolve, reject) => {
    const stop = () => reject(signal.reason as Error);
    if (signal.aborted) stop();
    signal.addEventListener("abort", stop, { once: true });
    work.then(resolve, reject).finally(() => signal.removeEventListener("abort", stop));
  });
}

async function look(photo: Blob, typedNumber: string, signal: AbortSignal) {
  signal.throwIfAborted();
  // A first download that takes too long goes on, so the next photo finds the files ready.
  const [reader, page] = await untilStopped(
    Promise.all([openReader(), readyToRead(photo)]),
    signal,
  );
  const reading = recognize(reader, page, typedNumber);
  try {
    return await untilStopped(reading, signal);
  } catch (error) {
    // Nobody waits for the answer any more: stop using the phone's processor.
    void closeReader();
    throw error;
  }
}

async function recognize(reader: Worker, page: HTMLCanvasElement, typedNumber: string) {
  await reader.setParameters({
    tessedit_pageseg_mode: PSM.SINGLE_BLOCK,
    // Dark bars are already turned over (photo.ts); the reader's own try doubles the time.
    tessedit_do_invert: "0",
  } as Parameters<Worker["setParameters"]>[0]);
  const { data } = await reader.recognize(page, {}, { blocks: true, text: false });
  const bill = parseBill(wordsOf(data));
  let again: number | null = null;
  if (bill.box && (!isProven(bill, bill.first) || bill.first % 100 !== 0)) {
    await reader.setParameters({ tessedit_pageseg_mode: PSM.SINGLE_LINE });
    const second = await reader.recognize(enlarge(page, bill.box));
    again = toPaise(second.data.text.replace(/\s+/g, ""));
  }
  return { ...decideTotal(bill, again), numberSeen: numberSeen(bill.rows, typedNumber) };
}
