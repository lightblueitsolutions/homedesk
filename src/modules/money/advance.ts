import { parseAmount, type PanelMode } from "./model";

/** The modes an advance can be taken in: never Pay Later, points or a prepaid balance. */
export const advanceModes = (modes: PanelMode[]): PanelMode[] =>
  modes.filter(
    (m) => !["pay_later", "loyalty_points", "prepaid_balance"].includes(m.base_key ?? ""),
  );

/** An empty amount is fine (the advance comes later); anything typed must be a valid amount. */
export const advanceProblem = (amount: string): boolean =>
  amount.trim() !== "" && !parseAmount(amount);
