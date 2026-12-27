import { t } from "@/core/i18n";
import { COMPLAINT_PHOTO_MAX_MB, photoRefusal } from "../model";

/** Why a picked file cannot be a complaint photo, in words. */
export const photoRefusalText = (file: File): string =>
  photoRefusal(file) === "too_big"
    ? t("complaints.photos.tooBig", {
        size: (file.size / (1024 * 1024)).toFixed(1),
        mb: COMPLAINT_PHOTO_MAX_MB,
      })
    : t("complaints.errors.file_type_invalid");
