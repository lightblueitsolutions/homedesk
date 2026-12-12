import Image from "next/image";
import { t } from "@/core/i18n";
import "./field-extras.css";

/**
 * The technician card on the customer's tracking page (Phase 3 section 12): the person's picture,
 * name, role and vehicle number, only when the company shows driver details (the database sends
 * nothing otherwise). The picture comes from the page's own link-checked picture address.
 */
export function TechnicianCard({
  code,
  name,
  role,
  vehicleNumber,
  hasPhoto,
}: {
  code: string;
  name: string;
  role?: string | null;
  vehicleNumber?: string | null;
  hasPhoto?: boolean;
}) {
  return (
    <div className="fx-tech" data-testid="technician-card">
      {hasPhoto ? (
        // Served by the tracking link's own route: never through the image optimiser (DL-3622).
        <Image
          className="fx-avatar fx-avatar--tracking"
          src={`/api/track/${code}/photo`}
          alt={t("fieldExtras.tracking.photoAlt", { name })}
          width={96}
          height={96}
          sizes="96px"
          unoptimized
        />
      ) : null}
      <div className="fx-tech__text">
        <p className="field-big">{name}</p>
        {role ? <p className="field-hint">{role}</p> : null}
        {vehicleNumber ? (
          <p className="field-hint">{t("field.tracking.vehicle", { number: vehicleNumber })}</p>
        ) : null}
      </div>
    </div>
  );
}
