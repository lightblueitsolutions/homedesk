"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button, Dialog, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import type { AdminErrorKey, AdminResult } from "../../admin-model";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

/** "Copy" on a role: asks for the new role's name, then opens the new role's editor. */
export function CopyRoleButton({
  sourceRoleId,
  sourceName,
  copy,
}: {
  sourceRoleId: string;
  sourceName: string;
  copy: WithKey<
    (input: { sourceRoleId: string; name: string }) => Promise<AdminResult<{ role_id: string }>>
  >;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [name, setName] = useState("");
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  return (
    <>
      <Button
        size="sm"
        variant="secondary"
        onClick={() => {
          setName(t("access.admin.roles.copyName", { name: sourceName }));
          setErrors([]);
          setOpen(true);
        }}
      >
        {t("access.admin.roles.copy")}
      </Button>
      <Dialog
        open={open}
        title={t("access.admin.roles.copyTitle", { name: sourceName })}
        description={t("access.admin.roles.copyHint")}
        onClose={() => setOpen(false)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setOpen(false)}>
              {t("access.admin.cancel")}
            </Button>
            <Button
              variant="primary"
              disabled={busy}
              onClick={async () => {
                setBusy(true);
                const r = await keyed(copy)({ sourceRoleId, name });
                setBusy(false);
                if (r.ok) router.push(`/staff/roles/${r.data.role_id}`);
                else setErrors(r.errors);
              }}
            >
              {t("access.admin.roles.copySubmit")}
            </Button>
          </>
        }
      >
        <Field label={t("access.admin.roles.name")}>
          <Input value={name} maxLength={60} onChange={(e) => setName(e.target.value)} />
        </Field>
        <Errors errors={errors} />
      </Dialog>
    </>
  );
}
