/** Every change carries the screen's one-time key (standard 1.3); reads and a trial import do not. */
const KEYED_OPS = [
  "create",
  "update",
  "addAddress",
  "updateAddress",
  "deleteAddress",
  "deleteNote",
  "deletePhoto",
  "removeFlag",
  "addNote",
  "editNote",
  "addFlag",
  "startPhoto",
  "abandonPhoto",
  "saveFlagType",
  "changeMobile",
  "merge",
  "anonymise",
  "importRows",
];

/** Does this request change something, so that it must carry a one-time key? */
export function needsRequestKey(body: Record<string, unknown>): boolean {
  return (
    KEYED_OPS.includes(body.op as string) && !(body.op === "importRows" && body.dryRun === true)
  );
}
