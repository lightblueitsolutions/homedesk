import type { MoneyResult } from "../model";

type Done = MoneyResult<unknown>;

export interface PaymentPanelActions {
  addInvoiceRow: (input: {
    jobId: string;
    invoiceNumber: string;
    amount: string;
    reason: string | null;
    requestKey: string;
  }) => Promise<Done>;
  correctInvoiceRow: (input: {
    rowId: string;
    direction: "plus" | "minus";
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<Done>;
  setInvoiceNumber: (input: {
    rowId: string;
    invoiceNumber: string;
    reason: string | null;
  }) => Promise<Done>;
  markNoInvoice: (input: {
    jobId: string;
    reason: string | null;
    requestKey: string;
  }) => Promise<Done>;
  setDeliveryFee: (input: {
    jobId: string;
    isCustomerPaying: boolean;
    amount: string | null;
    reason: string | null;
    requestKey: string;
  }) => Promise<Done>;
  recordPayment: (input: {
    jobId: string;
    kind: "advance" | "final" | "refund";
    modeId: string;
    amount: string;
    reference: string | null;
    reason: string | null;
    collectedByStaffId: string | null;
    collectedByDriverId: string | null;
    /** A Pay Later final above the customer's limit: the manager's reason (Phase 2 section 7.2). */
    payLaterOverrideReason?: string | null;
    requestKey: string;
  }) => Promise<Done>;
  overrideDriverLimit: (input: {
    jobId: string;
    driverId: string;
    reason: string;
  }) => Promise<Done>;
  /** Advance payment or Pay on delivery for this order (DL-852). */
  setPaymentChoice?: (input: { jobId: string; isAdvance: boolean }) => Promise<Done>;
  correctPayment: (input: {
    paymentId: string;
    direction: "plus" | "minus";
    modeId: string | null;
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<Done>;
}
