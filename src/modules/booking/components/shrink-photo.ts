import { drawSmaller } from "@/core/files/fit-photo";
import { MAX_PHOTO_BYTES } from "../model";

/** Makes a picked photo small enough to send over a phone line. Null when it is not a picture. */
export const shrinkPhoto = (file: File): Promise<Blob | null> => drawSmaller(file, MAX_PHOTO_BYTES);
