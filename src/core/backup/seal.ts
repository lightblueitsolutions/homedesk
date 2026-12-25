// The locked file format of a backup (DL-5230). Plain Node, no app code, so the restore script can
// use it without HomeDesk running.
//
// A file is: the mark "HDBACKUP1\n", one line of JSON (the header), then frames of up to 1 MB, each
// with its length, its locked bytes and its seal. Each frame's number and whether it is the last one
// are part of the seal, so a file that was changed, reordered or cut short cannot be opened. The
// file's own place is in the header, so one valid file cannot stand in for another.
//
// The file's own random key is locked once for each way of opening it: the owner's passphrase, and
// any public keys (used for a practice restore, so nobody needs the passphrase for that).
import {
  createCipheriv,
  createDecipheriv,
  createHash,
  createPrivateKey,
  createPublicKey,
  diffieHellman,
  generateKeyPairSync,
  hkdfSync,
  randomBytes,
  scrypt,
  type KeyObject,
} from "node:crypto";
import { Transform, type TransformCallback } from "node:stream";

const MARK = Buffer.from("HDBACKUP1\n");
const FRAME = 1024 * 1024;
const MAX_HEADER = 64 * 1024;
const SCRYPT = { N: 2 ** 16, r: 8, p: 1 } as const;
export const MIN_PASSPHRASE = 20;

type Locked = { iv: string; key: string; seal: string };
type Way =
  ({ kind: "passphrase"; salt: string } & Locked) | ({ kind: "x25519"; from: string } & Locked);
interface Header {
  v: 1;
  place: string;
  nonce: string;
  ways: Way[];
}
export interface Openers {
  passphrase: string;
  /** X25519 public keys, base64 of the SPKI DER form. */
  publicKeys?: string[];
}

/** The same words typed on another keyboard, or pasted with a space or line break at the end. */
export const tidyPassphrase = (p: string) => p.normalize("NFKC").trim();

const fromPassphrase = (passphrase: string, salt: Buffer) =>
  new Promise<Buffer>((ok, fail) =>
    scrypt(
      tidyPassphrase(passphrase),
      salt,
      32,
      { ...SCRYPT, maxmem: 256 * 1024 * 1024 },
      (e, k) => (e ? fail(e) : ok(k)),
    ),
  );

const fromPair = (mine: KeyObject, theirs: KeyObject) =>
  Buffer.from(
    hkdfSync(
      "sha256",
      diffieHellman({ privateKey: mine, publicKey: theirs }),
      Buffer.alloc(0),
      "homedesk-backup-1",
      32,
    ),
  );

function lock(wrap: Buffer, key: Buffer): Locked {
  const iv = randomBytes(12);
  const c = createCipheriv("aes-256-gcm", wrap, iv);
  const out = Buffer.concat([c.update(key), c.final()]);
  return {
    iv: iv.toString("base64"),
    key: out.toString("base64"),
    seal: c.getAuthTag().toString("base64"),
  };
}

function unlock(wrap: Buffer, l: Locked): Buffer | null {
  try {
    const d = createDecipheriv("aes-256-gcm", wrap, Buffer.from(l.iv, "base64"));
    d.setAuthTag(Buffer.from(l.seal, "base64"));
    return Buffer.concat([d.update(Buffer.from(l.key, "base64")), d.final()]);
  } catch {
    return null;
  }
}

/** 7 fixed bytes, 4 for the frame's number, 1 for "this is the last frame". */
function frameNonce(fixed: Buffer, n: number, last: boolean): Buffer {
  const b = Buffer.alloc(12);
  fixed.copy(b, 0, 0, 7);
  b.writeUInt32BE(n, 7);
  b[11] = last ? 1 : 0;
  return b;
}

export interface Sealer {
  /** Says which passphrase locks these files, without helping anyone to guess it. */
  lockId: string;
  /** Everything written to the returned stream comes out locked, for that place only. */
  seal(place: string): Transform;
}

/** The slow step from passphrase to key is done once here; every file still gets its own key. */
export async function makeSealer(openers: Openers): Promise<Sealer> {
  const passphrase = tidyPassphrase(openers.passphrase);
  if (passphrase.length < MIN_PASSPHRASE) throw new Error("backup_passphrase_too_short");
  const salt = randomBytes(16);
  const wrap = await fromPassphrase(passphrase, salt);
  const theirs = (openers.publicKeys ?? []).map((p) => {
    const k = createPublicKey({ key: Buffer.from(p, "base64"), format: "der", type: "spki" });
    if (k.asymmetricKeyType !== "x25519") throw new Error("backup_public_key_invalid");
    return k;
  });
  const id = await fromPassphrase(passphrase, Buffer.from("homedesk-backup-lock-id"));
  return {
    lockId: createHash("sha256").update(id).digest("hex").slice(0, 16),
    seal(place) {
      const key = randomBytes(32);
      const ways: Way[] = [
        { kind: "passphrase", salt: salt.toString("base64"), ...lock(wrap, key) },
        ...theirs.map((k): Way => {
          const mine = generateKeyPairSync("x25519");
          return {
            kind: "x25519",
            from: mine.publicKey.export({ format: "der", type: "spki" }).toString("base64"),
            ...lock(fromPair(mine.privateKey, k), key),
          };
        }),
      ];
      return lockStream(place, key, ways);
    },
  };
}

function lockStream(place: string, key: Buffer, ways: Way[]): Transform {
  const fixed = randomBytes(7);
  const header = Buffer.from(
    JSON.stringify({ v: 1, place, nonce: fixed.toString("base64"), ways } satisfies Header) + "\n",
  );
  const bound = createHash("sha256").update(MARK).update(header).digest();
  let n = 0;
  let held: Buffer[] = [];
  let size = 0;
  const frame = (data: Buffer, last: boolean) => {
    const c = createCipheriv("aes-256-gcm", key, frameNonce(fixed, n++, last));
    c.setAAD(bound);
    const body = Buffer.concat([c.update(data), c.final()]);
    const length = Buffer.alloc(4);
    length.writeUInt32BE(body.length);
    return Buffer.concat([length, body, c.getAuthTag()]);
  };
  const out = new Transform({
    transform(chunk: Buffer, _enc, done: TransformCallback) {
      held.push(chunk);
      size += chunk.length;
      // Always keeps something back, so the last frame can be marked as the last.
      if (size > FRAME) {
        const all = Buffer.concat(held);
        let at = 0;
        while (all.length - at > FRAME) {
          this.push(frame(all.subarray(at, at + FRAME), false));
          at += FRAME;
        }
        held = [all.subarray(at)];
        size = all.length - at;
      }
      done();
    },
    flush(done) {
      this.push(frame(Buffer.concat(held), true));
      done();
    },
  });
  out.push(Buffer.concat([MARK, header]));
  return out;
}

/** What someone has to open files with: more than one after the passphrase was changed. */
export class Keyring {
  readonly passphrases: string[];
  readonly privateKeys: string[];
  readonly #known = new Map<string, Promise<Buffer>>();
  /** privateKeys: X25519, base64 of the PKCS8 DER form. */
  constructor(by: { passphrases?: string[]; privateKeys?: string[] }) {
    this.passphrases = by.passphrases ?? [];
    this.privateKeys = by.privateKeys ?? [];
  }
  #wrap(passphrase: string, salt: string): Promise<Buffer> {
    const id = `${salt} ${passphrase}`;
    let k = this.#known.get(id);
    if (!k) this.#known.set(id, (k = fromPassphrase(passphrase, Buffer.from(salt, "base64"))));
    return k;
  }
  async open(ways: Way[]): Promise<Buffer | null> {
    for (const w of ways)
      for (const by of w.kind === "passphrase" ? this.passphrases : this.privateKeys) {
        const wrap =
          w.kind === "passphrase"
            ? await this.#wrap(by, w.salt)
            : fromPair(
                createPrivateKey({ key: Buffer.from(by, "base64"), format: "der", type: "pkcs8" }),
                createPublicKey({
                  key: Buffer.from(w.from, "base64"),
                  format: "der",
                  type: "spki",
                }),
              );
        const key = unlock(wrap, w);
        if (key) return key;
      }
    return null;
  }
}

/** The reverse. Fails, rather than handing back part of a file, when anything does not match. */
export function openStream(keys: Keyring, place: string): Transform {
  let held = Buffer.alloc(0);
  let ready: { key: Buffer; fixed: Buffer; bound: Buffer } | null = null;
  let n = 0;
  let ended = false;

  async function readHeader(): Promise<boolean> {
    if (held.length < MARK.length) return false;
    if (!held.subarray(0, MARK.length).equals(MARK)) throw new Error("not_a_homedesk_backup");
    const end = held.indexOf(10, MARK.length);
    if (end < 0) {
      if (held.length > MAX_HEADER) throw new Error("not_a_homedesk_backup");
      return false;
    }
    const header = JSON.parse(held.subarray(MARK.length, end).toString()) as Header;
    if (header.v !== 1) throw new Error("backup_from_a_newer_version");
    if (header.place !== place) throw new Error("backup_file_in_the_wrong_place");
    const key = await keys.open(header.ways);
    if (!key) throw new Error("wrong_passphrase_or_key");
    ready = {
      key,
      fixed: Buffer.from(header.nonce, "base64"),
      bound: createHash("sha256")
        .update(held.subarray(0, end + 1))
        .digest(),
    };
    held = held.subarray(end + 1);
    return true;
  }

  return new Transform({
    transform(chunk: Buffer, _enc, done: TransformCallback) {
      void (async () => {
        held = Buffer.concat([held, chunk]);
        if (!ready && !(await readHeader())) return;
        const { key, fixed, bound } = ready!;
        while (held.length >= 4) {
          const length = held.readUInt32BE(0);
          if (length > FRAME) throw new Error("backup_damaged");
          if (held.length < 4 + length + 16) break;
          if (ended) throw new Error("backup_damaged");
          const body = held.subarray(4, 4 + length);
          const seal = held.subarray(4 + length, 4 + length + 16);
          const open = (last: boolean) => {
            const d = createDecipheriv("aes-256-gcm", key, frameNonce(fixed, n, last));
            d.setAAD(bound);
            d.setAuthTag(seal);
            try {
              return Buffer.concat([d.update(body), d.final()]);
            } catch {
              return null;
            }
          };
          let plain = open(false);
          if (!plain) {
            plain = open(true);
            if (!plain) throw new Error("backup_damaged");
            ended = true;
          }
          n += 1;
          this.push(plain);
          held = held.subarray(4 + length + 16);
        }
      })().then(
        () => done(),
        (e: Error) => done(e),
      );
    },
    flush(done) {
      done(ended && held.length === 0 ? null : new Error("backup_cut_short"));
    },
  });
}

/** A throwaway pair for a practice restore: the public half may be shown, the private half not. */
export function practiceKeys(): { publicKey: string; privateKey: string } {
  const p = generateKeyPairSync("x25519");
  return {
    publicKey: p.publicKey.export({ format: "der", type: "spki" }).toString("base64"),
    privateKey: p.privateKey.export({ format: "der", type: "pkcs8" }).toString("base64"),
  };
}
