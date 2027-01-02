import "server-only";
import { cache } from "react";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { bindFormats, FALLBACK_REGIONAL, type Formats } from "./bound";
import {
  countryName,
  isDateFormat,
  isNumberFormat,
  isPostalLabel,
  isTimeFormat,
  resolveRegional,
  type BranchOverrides,
  type CompanyRegionalRow,
  type RegionalSettings,
  type RegionCountry,
  type RegionState,
} from "./formats";

/**
 * THE one place that reads regional settings (standard v4.1 §3.5). Read as the signed-in person
 * (row level security applies) and cached for the request, so every screen and component that asks
 * in the same request shares one database read.
 *
 *   const rs = await getRegionalSettings(me.tenantId);            // company default
 *   const rs = await getRegionalSettings(me.tenantId, branchId);  // a branch's record or screen
 *
 * With a branch, each value is the branch's own (when "This branch uses a different format" is on
 * and that field is set), else the company's (§3.4, §3.5). Null branch means "All branches" and
 * gives the company's values. A branch the person cannot see also gives the company's values.
 * Returns null only when the company row cannot be read.
 */
export const getRegionalSettings = cache(
  async (tenantId: string, branchId?: string | null): Promise<RegionalSettings | null> => {
    const [row, own] = await Promise.all([
      companyRow(tenantId),
      branchId ? branchOverrides(tenantId, branchId) : Promise.resolve(null),
    ]);
    if (!row) return null;
    return resolveRegional(row, own);
  },
);

/** The same formats as useFormats(), for server pages, messages and downloads. */
export async function getFormats(tenantId: string, branchId?: string | null): Promise<Formats> {
  return bindFormats((await getRegionalSettings(tenantId, branchId)) ?? FALLBACK_REGIONAL);
}

/**
 * The formats for a page nobody signs in to, found from the link's own code: a rating or
 * tracking link (the branch's formats), a booking link, a shared wallet page or a sign-in link (the
 * company's).
 */
export async function linkFormats(
  kind: "booking" | "rating" | "tracking" | "wallet" | "sign_in",
  token: string,
): Promise<Formats> {
  const { data } = await serverKeyClient().rpc("link_regional", { p_kind: kind, p_token: token });
  return bindFormats(data ? resolveRegional(data as CompanyRegionalRow, null) : FALLBACK_REGIONAL);
}

/** The company's support contact (standard §2.3), or null when the Owner has not given one yet. */
export interface SupportContact {
  name: string;
  email: string;
  /** International form, e.g. +919876543210. */
  phone: string;
}

export const getSupportContact = cache(async (tenantId: string): Promise<SupportContact | null> => {
  return supportFrom(await companyRow(tenantId));
});

/** The support contact from the company's settings row. */
export function supportFrom(row: Partial<CompanyRow> | null | undefined): SupportContact | null {
  if (!row?.support_name || !row.support_email || !row.support_phone) return null;
  return { name: row.support_name, email: row.support_email, phone: row.support_phone };
}

/** The country and state lists (the same for every company), for forms that pick a country or state. */
export const getRegionCatalogue = cache(
  async (): Promise<{ countries: RegionCountry[]; states: RegionState[] }> => {
    const db = await userClient();
    const [c, s] = await Promise.all([
      db
        .from("region_countries")
        .select(
          "code, phone_code, time_zone, currency_code, time_format, date_format, number_format, financial_year_start_month, sort_order, postal_label, postal_pattern, postal_example, has_states",
        )
        .order("sort_order"),
      db.from("region_states").select("code, country_code, name").order("name"),
    ]);
    type Row = Record<string, string>;
    const countries = ((c.data ?? []) as Row[]).flatMap((r): RegionCountry[] =>
      isTimeFormat(r.time_format) && isDateFormat(r.date_format) && isNumberFormat(r.number_format)
        ? [
            {
              code: String(r.code),
              name: countryName(String(r.code)),
              phoneCode: String(r.phone_code),
              timeZone: String(r.time_zone),
              currencyCode: String(r.currency_code),
              timeFormat: r.time_format,
              dateFormat: r.date_format,
              numberFormat: r.number_format,
              financialYearStartMonth: Number(r.financial_year_start_month) || 1,
              postalLabel: isPostalLabel(r.postal_label) ? r.postal_label : "postal_code",
              postalPattern: r.postal_pattern ? String(r.postal_pattern) : null,
              postalExample: r.postal_example ? String(r.postal_example) : null,
              hasStates: (r as Record<string, unknown>).has_states === true,
            },
          ]
        : [],
    );
    const states = ((s.data ?? []) as Row[]).map((r): RegionState => ({
      code: String(r.code),
      countryCode: String(r.country_code),
      name: String(r.name),
    }));
    return { countries, states };
  },
);

/**
 * The same settings from rows that were read already, together with others (the staff frame's own
 * read, DL-5752): the company's row, and the picked location's when there is one.
 */
export function regionalFrom(row: unknown, branch: unknown): RegionalSettings | null {
  return row ? resolveRegional(row as CompanyRegionalRow, overridesFrom(branch)) : null;
}

interface CompanyRow {
  country_code: string;
  state_code: string | null;
  phone_country_code: string;
  time_zone: string;
  currency_code: string;
  time_format: string;
  date_format: string;
  number_format: string;
  support_name: string | null;
  support_email: string | null;
  support_phone: string | null;
  customer_label_singular: string;
  customer_label_plural: string;
  clock_show_date: boolean;
  mask_phones: boolean;
  is_setup_shown: boolean;
}

// One read of a branch's own formats per request (row level security: a branch the person cannot
// see reads as nothing, so the company's values are used).
const branchOverrides = cache(
  async (tenantId: string, branchId: string): Promise<BranchOverrides | null> => {
    const db = await userClient();
    const { data } = await db
      .from("branches")
      .select(
        "uses_own_format, override_country_code, override_state_code, override_phone_country_code, override_time_zone, override_time_format, override_date_format, override_number_format",
      )
      .eq("tenant_id", tenantId)
      .eq("id", branchId)
      .maybeSingle();
    return overridesFrom(data);
  },
);

/**
 * The company's own words and screen choices, from the same one read as its formats: the customer
 * word, the date on the clock, whether phone numbers are hidden and whether the set-up steps show.
 * Null when it cannot be read.
 */
export const getCompanyLook = (tenantId: string): Promise<CompanyRow | null> =>
  companyRow(tenantId);

function overridesFrom(row: unknown): BranchOverrides | null {
  const r = row as Record<string, string | boolean | null> | null | undefined;
  if (!r?.uses_own_format) return null;
  const v = (k: string) => (typeof r[k] === "string" ? (r[k] as string) : null);
  return {
    country_code: v("override_country_code"),
    state_code: v("override_state_code"),
    phone_country_code: v("override_phone_country_code"),
    time_zone: v("override_time_zone"),
    time_format: v("override_time_format"),
    date_format: v("override_date_format"),
    number_format: v("override_number_format"),
  };
}

// One read of the company's row per request, shared by the helpers above.
const companyRow = cache(async (tenantId: string): Promise<CompanyRow | null> => {
  const db = await userClient();
  const { data } = await db
    .from("tenant_settings")
    .select(
      "country_code, state_code, phone_country_code, time_zone, currency_code, time_format, date_format, number_format, support_name, support_email, support_phone, customer_label_singular, customer_label_plural, clock_show_date, mask_phones, is_setup_shown",
    )
    .eq("tenant_id", tenantId)
    .maybeSingle();
  return (data as CompanyRow | null) ?? null;
});
