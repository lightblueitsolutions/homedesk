import { permissionLabel } from "./permission-label";
import { describeValue } from "./admin-model";

/** The fields a log row changed, with old and new value. */
export function changedFields(
  oldValues: Record<string, unknown> | null,
  newValues: Record<string, unknown> | null,
): Array<{ field: string; from: string | null; to: string }> {
  const keys = [...new Set([...Object.keys(oldValues ?? {}), ...Object.keys(newValues ?? {})])];
  return keys
    .filter((k) => !["tenant_id", "id", "created_by"].includes(k))
    .map((k) => {
      // A permission reads by its name on the role page, not by its key.
      const words = (v: unknown) =>
        k === "permission_key" && typeof v === "string" ? permissionLabel(v) : describeValue(v);
      return {
        field: k,
        from: oldValues ? words(oldValues[k]) : null,
        to: words(newValues?.[k]),
      };
    });
}
