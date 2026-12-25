// Which Quick Entry buttons sit in the top bar for one person (Ibrahim, 19 Dec 2026, DL-5100).
// Framework-free so it can be tested without a database.

/** A Quick Entry button as the top bar shows it, with the branches the person may use it in. */
export interface TopQuickButton {
  id: string;
  workspaceId: string;
  workspaceName: string;
  label: string;
  colour: string;
  icon: string;
  branches: Array<{ id: string; name: string }>;
}

type Row = Record<string, unknown>;

/**
 * A button shows only when all of these hold:
 *  - the button and its workspace (department) are switched on;
 *  - the button is switched on for the branch;
 *  - the branch is active, is one of the person's own branches, and offers that workspace.
 * The person must also be allowed to make first entries; the caller checks that before reading,
 * and the database checks it again when the button is used (create_quick_entry).
 */
export function pickTopQuickButtons(input: {
  myBranchIds: readonly string[];
  buttons: Row[];
  buttonBranches: Row[];
  branchWorkspaces: Row[];
  branches: Row[];
  workspaces: Row[];
}): TopQuickButton[] {
  const mine = new Set(input.myBranchIds);
  const branchName = new Map(
    input.branches
      .filter((b) => b.is_active !== false && mine.has(String(b.id)))
      .map((b) => [String(b.id), String(b.name)]),
  );
  const workspace = new Map(
    input.workspaces
      .filter((w) => w.is_active !== false)
      .map((w) => [
        String(w.id),
        { name: String(w.display_name), order: Number(w.sort_order) || 0 },
      ]),
  );
  const offers = new Set(
    input.branchWorkspaces
      .filter((l) => l.is_enabled !== false)
      .map((l) => `${String(l.branch_id)}:${String(l.workspace_id)}`),
  );
  const out: Array<TopQuickButton & { order: number; sort: number }> = [];
  for (const b of input.buttons) {
    if (b.is_active === false) continue;
    const ws = workspace.get(String(b.workspace_id));
    if (!ws) continue;
    const branches = input.buttonBranches
      .filter((l) => l.button_id === b.id && l.is_enabled !== false)
      .map((l) => String(l.branch_id))
      .filter((id) => branchName.has(id) && offers.has(`${id}:${String(b.workspace_id)}`))
      .filter((id, i, all) => all.indexOf(id) === i)
      .map((id) => ({ id, name: branchName.get(id)! }))
      .sort((x, y) => x.name.localeCompare(y.name));
    if (!branches.length) continue;
    out.push({
      id: String(b.id),
      workspaceId: String(b.workspace_id),
      workspaceName: ws.name,
      label: String(b.label),
      colour: String(b.colour ?? "blue"),
      icon: String(b.icon ?? "zap"),
      branches,
      order: ws.order,
      sort: Number(b.sort_order) || 0,
    });
  }
  return out
    .sort((x, y) => x.order - y.order || x.sort - y.sort || x.label.localeCompare(y.label))
    .map((x) => ({
      id: x.id,
      workspaceId: x.workspaceId,
      workspaceName: x.workspaceName,
      label: x.label,
      colour: x.colour,
      icon: x.icon,
      branches: x.branches,
    }));
}

const list = (v: unknown): Row[] =>
  Array.isArray(v) ? (v as Row[]) : v && typeof v === "object" ? [v as Row] : [];

/** Turns the one embedded read (buttons with workspace, links, branch and branch workspaces) into lists. */
export function flattenTopQuick(buttons: Row[]): {
  buttons: Row[];
  buttonBranches: Row[];
  branchWorkspaces: Row[];
  branches: Row[];
  workspaces: Row[];
} {
  const out = {
    buttons: [] as Row[],
    buttonBranches: [] as Row[],
    branchWorkspaces: [] as Row[],
    branches: [] as Row[],
    workspaces: [] as Row[],
  };
  for (const b of buttons) {
    out.buttons.push(b);
    out.workspaces.push(...list(b.workspaces));
    for (const l of list(b.quick_entry_button_branches)) {
      out.buttonBranches.push(l);
      for (const br of list(l.branches)) {
        out.branches.push(br);
        out.branchWorkspaces.push(...list(br.branch_workspaces));
      }
    }
  }
  return out;
}
