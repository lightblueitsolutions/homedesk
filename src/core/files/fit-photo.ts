/** Every private store takes photos up to this size (DL-6230). */
export const PHOTO_LIMIT = 5 * 1024 * 1024;
/** From here a photo is made smaller before it goes over a phone line. */
const WORTH_IT = 2 * 1024 * 1024;
const MAX_SIDE = 2000;

/**
 * A photo drawn again as JPEG, at most 2000 dots on its long side and `maxBytes` big. Drawing it again
 * also leaves behind where it was taken. Null when this browser cannot open the file as a picture.
 */
export async function drawSmaller(file: Blob, maxBytes: number): Promise<Blob | null> {
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(file);
  } catch {
    return null;
  }
  const scale = Math.min(1, MAX_SIDE / Math.max(bitmap.width, bitmap.height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(bitmap.width * scale));
  canvas.height = Math.max(1, Math.round(bitmap.height * scale));
  const ctx = canvas.getContext("2d");
  if (!ctx) return null;
  // A see-through picture gets a white ground, as JPEG has none.
  ctx.fillStyle = "white";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  bitmap.close();
  for (const quality of [0.85, 0.7, 0.5]) {
    const blob = await new Promise<Blob | null>((res) => canvas.toBlob(res, "image/jpeg", quality));
    if (blob && blob.size <= maxBytes) return blob;
  }
  return null;
}

/** A photo worth making smaller. Every other file can be used at once. */
export const isBigPhoto = (file: File): boolean =>
  file.size > WORTH_IT && file.type.startsWith("image/");

let making = 0;
const listeners = new Set<() => void>();
const tell = (by: number) => {
  making += by;
  for (const l of listeners) l();
};
/** For useMakingPhoto: is a photo being made smaller at this moment? */
export const isMakingPhoto = (): boolean => making > 0;
export const onMakingPhoto = (listener: () => void): (() => void) => {
  listeners.add(listener);
  return () => void listeners.delete(listener);
};

/**
 * The file to send for a file a person picked or took: phones make photos of 5 to 12 MB, which no
 * store takes. A big photo comes back smaller; a small one, and a file that is no picture, stays as
 * it is. One that cannot be made smaller also stays, and the screen's own size check answers.
 */
export async function fitPhoto(file: File): Promise<File> {
  if (!isBigPhoto(file)) return file;
  tell(+1);
  const small = await drawSmaller(file, PHOTO_LIMIT).finally(() => tell(-1));
  if (!small || small.size >= file.size) return file;
  const name = `${file.name.replace(/\.[^.]*$/, "") || "photo"}.jpg`;
  return new File([small], name, { type: "image/jpeg", lastModified: file.lastModified });
}
