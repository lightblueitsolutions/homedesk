import type { WithKey } from "@/core/idempotency/keyed";
import type { CompleteAndCollect } from "@/modules/money/components/CollectDialog";
import type { JobPanel, JobPayment } from "@/modules/money/model";
import type { FileMeta, UploadTicket } from "../direct-upload";
import type { JobsResult } from "../model";
import type { JobNoteActions } from "./JobNotesPanel";

type Done = JobsResult<unknown>;

export interface JobSheetActions {
  confirm: WithKey<(jobId: string) => Promise<Done>>;
  move: WithKey<
    (input: { jobId: string; stageId: string; reason: string | null }) => Promise<Done>
  >;
  /** Cancel with one of the company's reasons and an explanation (DL-322). */
  cancel: WithKey<
    (input: { jobId: string; categoryId: string; text: string | null }) => Promise<Done>
  >;
  decideCancel: WithKey<
    (input: { jobId: string; approve: boolean; note: string | null }) => Promise<Done>
  >;
  decideVerification: WithKey<
    (input: {
      jobId: string;
      approve: boolean;
      note: string | null;
      outcome: "cancel" | "back_to_new" | null;
    }) => Promise<Done>
  >;
  setMobile: WithKey<(input: { jobId: string; mobile: string }) => Promise<Done>>;
  setValue: WithKey<
    (input: {
      jobId: string;
      fieldId: string;
      value: string | number | boolean | null;
      reason: string | null;
    }) => Promise<Done>
  >;
  /** Records a job file and returns a one-time upload ticket (the browser then sends the file). */
  prepareUpload: WithKey<(meta: FileMeta) => Promise<JobsResult<UploadTicket>>>;
  abandonUpload: WithKey<(attachmentId: string) => Promise<Done>>;
  fileLink: (path: string) => Promise<string | null>;
  /** Takes a wrong photo off the order (DL-5905). */
  removeFile?: WithKey<(input: { attachmentId: string; reason: string }) => Promise<Done>>;
  notes?: JobNoteActions;
}

/**
 * The last step with money (DL-854): when given, "Move to Completed" opens the money module's
 * "Collect payment and complete" window instead of moving straight away.
 */
export interface SheetCollect {
  panel: JobPanel;
  payment: JobPayment;
  currency: string;
  action: CompleteAndCollect;
}

export interface SheetPermissions {
  move: boolean;
  cancel: boolean;
  approveCancel: boolean;
  verify: boolean;
  /** "Dispatch" in this branch: shows the link to the field module's dispatch panel. */
  dispatch?: boolean;
}
