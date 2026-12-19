"use client";

import { useEffect, useState } from "react";
import { ActionButton } from "@/core/ui";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { errorText } from "./format";
import type { FileRemoval } from "../types";

/**
 * After a customer's details are removed: files still waiting to be deleted from storage, with the
 * last error and "Try again". Nothing is shown once every file is gone (DL-053).
 */
export function FileRemovalStatus({ customerId }: { customerId: string }) {
  const { repo } = useCustomers();
  const t = useLabelled();
  const [waiting, setWaiting] = useState<FileRemoval[]>([]);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);

  useEffect(() => {
    let live = true;
    repo
      .fileRemovals(customerId)
      .then((rows) => live && setWaiting(rows))
      .catch((e: unknown) => live && setProblem(errorText(e)));
    return () => {
      live = false;
    };
  }, [repo, customerId]);

  if (!waiting.length && !problem) return null;
  const failed = waiting.some((w) => w.status === "failed");
  const lastError = waiting.find((w) => w.last_error)?.last_error ?? null;

  const retry = async () => {
    setBusy(true);
    setProblem(null);
    try {
      setWaiting(await repo.retryFileRemovals(customerId));
    } catch (e) {
      setProblem(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className={failed ? "cust-error" : "cust-banner"} role={failed ? "alert" : "status"}>
      {waiting.length ? (
        <p>
          {t(failed ? "customers.removals.failed" : "customers.removals.waiting", {
            n: waiting.length,
          })}
          {lastError ? ` ${t("customers.removals.lastError", { error: lastError })}` : null}
        </p>
      ) : null}
      {problem ? <p>{problem}</p> : null}
      <ActionButton
        busy={busy}
        busyLabel={t("customers.removals.trying")}
        doneLabel={false}
        variant="secondary"
        onAction={retry}
      >
        {t("customers.removals.retry")}
      </ActionButton>
    </div>
  );
}
