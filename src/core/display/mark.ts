/** The company's screen display switches, as the staff frame draws them. */
export interface ScreenDisplay {
  showDate: boolean;
  hidePhones: boolean;
}

/**
 * The switches from the company's settings row. Numbers stay hidden when the row could not be read:
 * a missing answer never shows more (DL-5247).
 */
export function screenDisplay(row: unknown): ScreenDisplay {
  const r = row as { clock_show_date?: boolean; mask_phones?: boolean } | null | undefined;
  return { showDate: r?.clock_show_date === true, hidePhones: r?.mask_phones !== false };
}

/** One short text for the switches, so an open screen can tell that the Owner changed one. */
export function displayMark(d: ScreenDisplay): string {
  return `date:${d.showDate ? "on" : "off"}|phones:${d.hidePhones ? "hidden" : "shown"}`;
}
