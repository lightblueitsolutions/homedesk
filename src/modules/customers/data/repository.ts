import type {
  Address,
  AddressInput,
  Attachment,
  BranchOption,
  CustomerCard,
  CustomerDetail,
  CustomerEdit,
  CustomerHistory,
  CustomerListRow,
  CustomerListExtras,
  FileRemoval,
  OpenWorkAnswer,
  FindParams,
  FlagType,
  ImportResult,
  MergePreview,
  NewCustomer,
  Note,
} from "../types";
import type { ImportRow } from "../lib/csv";

/**
 * The one door between the customer screens and the data. Every call runs as the signed-in user,
 * so row level security and the database rules apply (Playbook 10.1). Nothing is ever deleted:
 * addresses, notes and photos are soft-deleted to the recycle bin, flags are removed with a reason.
 */
export interface CustomersRepository {
  find(params: FindParams): Promise<CustomerListRow[]>;
  /** Orders, points and member flag for one page of the directory (at most 200 ids). */
  listExtras(ids: string[]): Promise<CustomerListExtras>;
  byMobile(mobile: string): Promise<CustomerCard | null>;
  get(id: string): Promise<CustomerDetail | null>;
  /** Orders, payments, ratings and changes of one customer, each list at most `limit` long. */
  history(id: string, limit: number): Promise<CustomerHistory | null>;
  create(input: NewCustomer): Promise<{ id: string; isExisting: boolean }>;
  update(id: string, patch: CustomerEdit): Promise<void>;

  addAddress(customerId: string, input: AddressInput): Promise<Address>;
  updateAddress(id: string, patch: Partial<AddressInput>): Promise<void>;
  deleteAddress(id: string, reason: string): Promise<void>;

  addNote(customerId: string, body: string): Promise<Note>;
  editNote(id: string, body: string): Promise<void>;
  deleteNote(id: string, reason: string): Promise<void>;

  addFlag(customerId: string, flagTypeId: string): Promise<void>;
  removeFlag(customerFlagId: string, reason: string): Promise<void>;

  addPhoto(customerId: string, file: File): Promise<Attachment>;
  deletePhoto(id: string, reason: string): Promise<void>;
  /** A short-lived link to view a stored file (10 minutes). */
  photoUrl(attachment: Attachment): Promise<string | null>;

  flagTypes(): Promise<FlagType[]>;
  saveFlagType(input: Partial<FlagType> & { name: string }): Promise<void>;
  branches(): Promise<BranchOption[]>;

  changeMobile(id: string, newMobile: string, reason: string): Promise<void>;
  mergePreview(keepId: string, mergeId: string): Promise<MergePreview>;
  merge(keepId: string, mergeId: string, reason: string): Promise<Record<string, number>>;
  /** Orders and leads that are still open: the details can be removed only when there are none. */
  openWork(customerId: string): Promise<OpenWorkAnswer>;
  /** Removes personal details; the server then deletes the stored files and confirms each one. */
  anonymise(id: string, reason: string, confirm: string): Promise<void>;
  /** Files of this customer still waiting to be deleted from storage (empty when all are gone). */
  fileRemovals(customerId: string): Promise<FileRemoval[]>;
  /** Tries the waiting deletions again; returns what is still waiting. */
  retryFileRemovals(customerId: string): Promise<FileRemoval[]>;
  /** branchId: the branch new customers belong to (DL-5417). */
  importRows(rows: ImportRow[], dryRun: boolean, branchId: string | null): Promise<ImportResult>;
}
