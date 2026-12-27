"use client";

import type { ReactNode } from "react";
import { t } from "@/core/i18n";
import { Badge } from "@/core/ui";
import { ListScreen, linesToArray, type FieldDef, type ListConfig } from "./ListScreen";
import {
  badPlaceholder,
  isPhone,
  isVehicleNumber,
  normaliseVehicleNumber,
  placeholders,
  MAX_CUSTOM_FIELDS,
  MAX_QUICK_ENTRY_BUTTONS,
} from "../validation";
import {
  colours,
  customFieldTypes,
  quickEntryIcons,
  recurringEvents,
  templateEvents,
} from "../types";

const opts = (keys: readonly string[], prefix: string) =>
  keys.map((k) => ({ value: k, label: t(`${prefix}.${k}`) }));

const yesNo = (v: unknown) => (
  <Badge dot={false} tone={v ? "brand" : "neutral"}>
    {t(v ? "settings.common.yes" : "settings.common.no")}
  </Badge>
);

const colourCell = (v: unknown) => (
  <>
    <span className="settings-swatch" data-colour={String(v)} aria-hidden="true" />
    {t(`settings.colours.${String(v)}`)}
  </>
);

const nameField = (key = "name", max = 80): FieldDef => ({
  key,
  labelKey: "settings.common.name",
  kind: "text",
  required: true,
  maxLength: max,
});

// ------------------------------------------------------------------ custom fields (5.3)
const customFields: ListConfig = {
  titleKey: "settings.customFields.title",
  breadcrumbKey: "settings.breadcrumb",
  addKey: "settings.customFields.add",
  emptyKey: "settings.customFields.empty",
  table: "workspace_custom_fields",
  scope: "workspace",
  columns: [
    { key: "label", headerKey: "settings.customFields.label" },
    {
      key: "field_type",
      headerKey: "settings.customFields.type",
      render: (r) => t(`settings.fieldTypes.${String(r.field_type)}`),
    },
    {
      key: "is_visible_to_field",
      headerKey: "settings.customFields.visibleToField",
      render: (r) => yesNo(r.is_visible_to_field),
    },
  ],
  fields: [
    {
      key: "label",
      labelKey: "settings.customFields.label",
      kind: "text",
      required: true,
      maxLength: 60,
    },
    {
      key: "field_type",
      labelKey: "settings.customFields.type",
      kind: "select",
      required: true,
      options: opts(customFieldTypes, "settings.fieldTypes"),
      lockedOnEdit: true,
      hintKey: "settings.customFields.typeHint",
    },
    {
      key: "options_text",
      labelKey: "settings.customFields.options",
      kind: "lines",
      hintKey: "settings.customFields.optionsHint",
      showIf: (v) => v.field_type === "dropdown",
    },
    {
      key: "required_before_stage_id",
      labelKey: "settings.customFields.requiredBefore",
      kind: "select",
      optionsFrom: {
        table: "workspace_stages",
        emptyLabelKey: "settings.customFields.never",
        hideTags: ["cancelled"],
      },
    },
    {
      key: "is_visible_to_field",
      labelKey: "settings.customFields.visibleToField",
      kind: "toggle",
    },
  ],
  defaults: {
    label: "",
    field_type: "text",
    options_text: "",
    required_before_stage_id: "",
    is_visible_to_field: true,
  },
  fromRow: (r) => ({
    ...r,
    options_text: Array.isArray(r.options) ? (r.options as string[]).join("\n") : "",
    required_before_stage_id: r.required_before_stage_id ?? "",
  }),
  toRow: (v) => ({
    label: String(v.label).trim(),
    field_type: v.field_type,
    options: v.field_type === "dropdown" ? linesToArray(v.options_text) : null,
    required_before_stage_id: v.required_before_stage_id ? v.required_before_stage_id : null,
    is_visible_to_field: Boolean(v.is_visible_to_field),
  }),
  validate: (v) =>
    v.field_type === "dropdown" && linesToArray(v.options_text).length === 0
      ? "settings.errors.optionsNeeded"
      : null,
  addBlocked: (rows) =>
    rows.filter((r) => r.is_active).length >= MAX_CUSTOM_FIELDS
      ? "settings.customFields.limit"
      : null,
};

// ------------------------------------------------------------------ quick entry (5.4)
const quickEntry: ListConfig = {
  titleKey: "settings.quickEntry.title",
  breadcrumbKey: "settings.breadcrumb",
  addKey: "settings.quickEntry.add",
  emptyKey: "settings.quickEntry.empty",
  table: "quick_entry_buttons",
  scope: "workspace",
  columns: [
    { key: "label", headerKey: "settings.quickEntry.label" },
    { key: "colour", headerKey: "settings.common.colour", render: (r) => colourCell(r.colour) },
    {
      key: "icon",
      headerKey: "settings.quickEntry.icon",
      render: (r) => t(`settings.icons.${String(r.icon)}`),
    },
  ],
  fields: [
    {
      key: "label",
      labelKey: "settings.quickEntry.label",
      kind: "text",
      required: true,
      maxLength: 20,
    },
    {
      key: "colour",
      labelKey: "settings.common.colour",
      kind: "select",
      required: true,
      options: opts(colours, "settings.colours"),
    },
    {
      key: "icon",
      labelKey: "settings.quickEntry.icon",
      kind: "select",
      required: true,
      options: opts(quickEntryIcons, "settings.icons"),
    },
    {
      key: "pre_filled_note",
      labelKey: "settings.quickEntry.note",
      kind: "longtext",
      maxLength: 300,
    },
  ],
  links: {
    table: "quick_entry_button_branches",
    labelKey: "settings.quickEntry.branches",
    noneOfferedKey: "settings.quickEntry.noneOffered",
  },
  defaults: { label: "", colour: "blue", icon: "zap", pre_filled_note: "" },
  toRow: (v) => ({
    label: String(v.label).trim(),
    colour: v.colour,
    icon: v.icon,
    pre_filled_note: String(v.pre_filled_note ?? "").trim() || null,
  }),
  addBlocked: (rows) =>
    rows.filter((r) => r.is_active).length >= MAX_QUICK_ENTRY_BUTTONS
      ? "settings.quickEntry.limit"
      : null,
};

// ------------------------------------------------------------------ transport options (5.6)
const transport: ListConfig = {
  titleKey: "settings.transport.title",
  breadcrumbKey: "settings.breadcrumb",
  addKey: "settings.transport.add",
  emptyKey: "settings.transport.empty",
  table: "transport_options",
  scope: "tenant",
  columns: [
    { key: "name", headerKey: "settings.common.name" },
    {
      key: "needs_driver",
      headerKey: "settings.transport.needsDriver",
      render: (r) => yesNo(r.needs_driver),
    },
    {
      key: "is_external",
      headerKey: "settings.transport.isExternal",
      render: (r) => yesNo(r.is_external),
    },
  ],
  fields: [
    { ...nameField("name", 60) },
    { key: "needs_driver", labelKey: "settings.transport.needsDriver", kind: "toggle" },
    { key: "is_external", labelKey: "settings.transport.isExternal", kind: "toggle" },
  ],
  defaults: { name: "", needs_driver: false, is_external: false },
  toRow: (v) => ({
    name: String(v.name).trim(),
    needs_driver: Boolean(v.needs_driver),
    is_external: Boolean(v.is_external),
  }),
};

// ------------------------------------------------------------------ vehicles (5.6)
const vehicles: ListConfig = {
  titleKey: "settings.vehicles.title",
  breadcrumbKey: "settings.breadcrumb",
  addKey: "settings.vehicles.add",
  emptyKey: "settings.vehicles.empty",
  table: "vehicles",
  scope: "tenant",
  columns: [
    { key: "name", headerKey: "settings.common.name" },
    { key: "vehicle_number", headerKey: "settings.vehicles.number" },
  ],
  fields: [
    { ...nameField("name", 60) },
    {
      key: "vehicle_number",
      labelKey: "settings.vehicles.number",
      kind: "text",
      required: true,
      maxLength: 20,
    },
  ],
  links: { table: "vehicle_branches", labelKey: "settings.common.branches" },
  defaults: { name: "", vehicle_number: "" },
  toRow: (v) => ({
    name: String(v.name).trim(),
    vehicle_number: normaliseVehicleNumber(String(v.vehicle_number)),
  }),
  validate: (v, rows, editing) => {
    if (!isVehicleNumber(String(v.vehicle_number))) return "settings.errors.vehicleNumber";
    const key = (s: string) => s.toUpperCase().replace(/[^A-Z0-9]/g, "");
    return rows.some(
      (r) =>
        r.id !== editing?.id && key(String(r.vehicle_number)) === key(String(v.vehicle_number)),
    )
      ? "settings.errors.vehicleDuplicate"
      : null;
  },
};

// ------------------------------------------------------------------ external drivers (5.6)
const externalDrivers: ListConfig = {
  titleKey: "settings.drivers.title",
  breadcrumbKey: "settings.breadcrumb",
  addKey: "settings.drivers.add",
  emptyKey: "settings.drivers.empty",
  table: "external_drivers",
  scope: "tenant",
  columns: [
    { key: "name", headerKey: "settings.common.name" },
    { key: "phone", headerKey: "settings.drivers.phone" },
    { key: "vehicle_number", headerKey: "settings.vehicles.number" },
    { key: "vehicle_type", headerKey: "settings.drivers.vehicleType" },
  ],
  fields: [
    { ...nameField("name", 120) },
    {
      key: "phone",
      labelKey: "settings.drivers.phone",
      kind: "tel",
      required: true,
      maxLength: 15,
    },
    {
      key: "vehicle_number",
      labelKey: "settings.vehicles.number",
      kind: "text",
      required: true,
      maxLength: 20,
    },
    {
      key: "vehicle_type",
      labelKey: "settings.drivers.vehicleType",
      kind: "text",
      maxLength: 60,
      hintKey: "settings.drivers.vehicleTypeHint",
    },
    { key: "notes", labelKey: "settings.drivers.notes", kind: "longtext", maxLength: 1000 },
  ],
  links: { table: "external_driver_branches", labelKey: "settings.common.branches" },
  defaults: { name: "", phone: "", vehicle_number: "", vehicle_type: "", notes: "" },
  toRow: (v) => ({
    name: String(v.name).trim(),
    phone: String(v.phone).trim(),
    vehicle_number: normaliseVehicleNumber(String(v.vehicle_number)),
    vehicle_type: String(v.vehicle_type ?? "").trim() || null,
    notes: String(v.notes ?? "").trim() || null,
  }),
  validate: (v) =>
    !isPhone(String(v.phone))
      ? "settings.errors.phone"
      : !isVehicleNumber(String(v.vehicle_number))
        ? "settings.errors.vehicleNumber"
        : null,
};

// ------------------------------------------------------------------ message templates (5.7)
const templates: ListConfig = {
  titleKey: "settings.templates.title",
  breadcrumbKey: "settings.breadcrumb",
  addKey: "settings.templates.add",
  emptyKey: "settings.templates.empty",
  table: "message_templates",
  scope: "workspace",
  columns: [
    { key: "name", headerKey: "settings.common.name" },
    {
      key: "when_used",
      headerKey: "settings.templates.whenUsed",
      render: (r) => t(`settings.events.${String(r.when_used)}`),
    },
    { key: "message_text", headerKey: "settings.templates.text" },
  ],
  fields: [
    { ...nameField("name", 80) },
    {
      key: "when_used",
      labelKey: "settings.templates.whenUsed",
      kind: "select",
      required: true,
      options: opts(templateEvents, "settings.events"),
    },
    {
      key: "message_text",
      labelKey: "settings.templates.text",
      kind: "longtext",
      required: true,
      maxLength: 1000,
      hintKey: "settings.templates.placeholders",
      showIf: (v) =>
        v.when_used !== "points_expiring" && !recurringEvents.includes(String(v.when_used)),
    },
    {
      key: "message_text",
      labelKey: "settings.templates.text",
      kind: "longtext",
      required: true,
      maxLength: 1000,
      hintKey: "settings.templates.pointsPlaceholders",
      showIf: (v) => v.when_used === "points_expiring",
    },
    {
      key: "message_text",
      labelKey: "settings.templates.text",
      kind: "longtext",
      required: true,
      maxLength: 1000,
      hintKey: "settings.templates.recurringPlaceholders",
      showIf: (v) => recurringEvents.includes(String(v.when_used)),
    },
  ],
  defaults: { name: "", when_used: "custom", message_text: "" },
  toRow: (v) => ({
    name: String(v.name).trim(),
    when_used: v.when_used,
    message_text: String(v.message_text).trim(),
  }),
  validate: (v) =>
    badPlaceholder(String(v.message_text), String(v.when_used))
      ? "settings.errors.placeholder"
      : null,
};

/** The same list without the recurring order messages, for a company that has those off. */
const templatesWithoutRecurring: ListConfig = {
  ...templates,
  fields: templates.fields.map((f) =>
    f.key === "when_used"
      ? {
          ...f,
          options: opts(
            templateEvents.filter((e) => !recurringEvents.includes(e)),
            "settings.events",
          ),
        }
      : f,
  ),
  isRowShown: (r) => !recurringEvents.includes(String(r.when_used)),
};

export const CustomFieldsScreen = () => <ListScreen config={customFields} />;
export const QuickEntryScreen = () => <ListScreen config={quickEntry} />;
export const TransportScreen = () => <ListScreen config={transport} />;
export const VehiclesScreen = () => <ListScreen config={vehicles} />;
export const ExternalDriversScreen = ({ phoneCode }: { phoneCode: string }) => (
  <ListScreen config={externalDrivers} phoneCode={phoneCode} />
);
export const TemplatesScreen = ({ recurring, tabs }: { recurring: boolean; tabs?: ReactNode }) => (
  <ListScreen config={recurring ? templates : templatesWithoutRecurring} tabs={tabs} />
);
export { placeholders };
