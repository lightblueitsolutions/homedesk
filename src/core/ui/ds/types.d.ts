// HomeDesk components — documentation types. window.HomeDesk at runtime.
import type { ReactNode, ChangeEvent, InputHTMLAttributes, SelectHTMLAttributes } from "react";

export type Tone = "neutral" | "brand" | "info" | "warn" | "danger";
export type IconName =
  | "grid" | "orders" | "truck" | "flask" | "pill" | "bed" | "users" | "wallet"
  | "chart" | "settings" | "search" | "chevronDown" | "chevronRight" | "check"
  | "alert" | "clock" | "plus" | "filter" | "panelLeft" | "bell" | "x"
  | "arrowUp" | "arrowDown" | "more" | "pin" | "receipt" | "spark"
  | "wrench" | "bolt" | "package" | "cart" | "utensils" | "shirt" | "broom";

export interface IconProps {
  /** One of the bundled glyphs. Product code may pass any 20px node instead. */
  name: IconName;
  /** Box in px. 20 default, 16 in dense rows and badges, 24 in the rail brand block. */
  size?: number;
  strokeWidth?: number;
}
export function Icon(props: IconProps): JSX.Element;

export interface ButtonProps {
  /** primary = the one committing action on the screen. danger is outline-only, in both themes. */
  variant?: "primary" | "secondary" | "ghost" | "danger";
  size?: "sm" | "md" | "lg";
  icon?: ReactNode;
  iconRight?: ReactNode;
  fullWidth?: boolean;
  disabled?: boolean;
  type?: "button" | "submit" | "reset";
  /** Required when there is no children — it is the accessible name and the tooltip. */
  title?: string;
  /**
   * Set it on a button that removes, cancels or pays with no question in between: a press made
   * before the page is ready is then not kept and given later (DL-5936). Better: ask first.
   */
  actsAtOnce?: boolean;
  onClick?: () => void;
  children?: ReactNode;
}
export function Button(props: ButtonProps): JSX.Element;

export interface BadgeProps {
  tone?: Tone;
  /** A 12px icon. Pass one for every status badge; the dot is the fallback. */
  glyph?: ReactNode;
  /** false removes the dot. Only for badges that are not statuses. */
  dot?: boolean;
  children: ReactNode;
}
export function Badge(props: BadgeProps): JSX.Element;
export function Count(props: { children: ReactNode }): JSX.Element;

export interface FieldProps {
  label?: string;
  /** Replaces hint when present and paints the control border danger. */
  error?: string;
  hint?: string;
  required?: boolean;
  id?: string;
  name?: string;
  children: ReactNode;
}
export function Field(props: FieldProps): JSX.Element;
export function Input(props: InputHTMLAttributes<HTMLInputElement> & { invalid?: boolean; mono?: boolean }): JSX.Element;
export function Select(props: SelectHTMLAttributes<HTMLSelectElement> & { options: Array<{ value: string; label: string }> }): JSX.Element;

export interface CardProps {
  title?: string;
  subtitle?: string;
  actions?: ReactNode;
  footer?: ReactNode;
  /** Drops body padding — for a table or list that owns its own edges. */
  flush?: boolean;
  children: ReactNode;
}
export function Card(props: CardProps): JSX.Element;

export interface StatTileProps {
  label: string;
  /** Pre-formatted. The tile does not format numbers; the caller owns currency and grouping. */
  value: string | number;
  unit?: string;
  delta?: { value: string; direction?: "up" | "down" | "flat" };
  caption?: string;
  icon?: ReactNode;
}
export function StatTile(props: StatTileProps): JSX.Element;

export interface Column<R = any> {
  key: string;
  header: string;
  width?: string;
  align?: "left" | "right" | "center";
  /** Right-aligns and sets tabular mono figures. Use for money and quantities. */
  numeric?: boolean;
  /** Mono, 12px — order numbers, branch and department codes. */
  code?: boolean;
  render?: (row: R) => ReactNode;
}
export interface DataTableProps<R = any> {
  columns: Column<R>[];
  rows: R[];
  dense?: boolean;
  empty?: ReactNode;
  onRowClick?: (row: R) => void;
}
export function DataTable<R = any>(props: DataTableProps<R>): JSX.Element;

export interface TabsProps {
  items: Array<{ id: string; label: string; count?: number }>;
  value: string;
  onChange?: (id: string) => void;
}
export function Tabs(props: TabsProps): JSX.Element;

export interface StageTrackProps {
  /** The department's own stages, in the client's own words. Exactly one `current`. */
  stages: Array<{ id?: string; label: string; state?: "done" | "current" | "todo"; meta?: string }>;
  orientation?: "horizontal" | "vertical";
}
export function StageTrack(props: StageTrackProps): JSX.Element;

export interface PageHeaderProps {
  title: string;
  breadcrumbs?: string[];
  meta?: ReactNode;
  actions?: ReactNode;
  /** A <Tabs> element. It sits on the header's bottom rule. */
  tabs?: ReactNode;
}
export function PageHeader(props: PageHeaderProps): JSX.Element;

export interface DialogProps {
  open?: boolean;
  title: string;
  description?: string;
  size?: "default" | "wide";
  footer?: ReactNode;
  onClose?: () => void;
  children?: ReactNode;
}
export function Dialog(props: DialogProps): JSX.Element | null;

export interface NavEntry {
  id: string;
  label: string;
  icon?: ReactNode;
  /** A number shown as a pill. Omit it rather than showing 0. */
  count?: number;
  /** Paints the count danger — overdue, unpaid, blocked. */
  alert?: boolean;
  /** One level of children, no more. */
  items?: NavEntry[];
}
export interface SidebarProps {
  /** `wordmark` replaces the typed name with the real lockup art — pass the reversed wordmark SVG. */
  product?: { name: string; mark?: ReactNode; wordmark?: ReactNode };
  /** The branch switcher. Omit for a single-branch client. */
  branch?: { label?: string; name: string };
  onBranchChange?: () => void;
  groups: Array<{ id: string; label?: string; defaultOpen?: boolean; items: NavEntry[] }>;
  activeId?: string;
  onNavigate?: (id: string, item: NavEntry) => void;
  /** Uncontrolled when omitted; the rail keeps its own collapsed state. */
  collapsed?: boolean;
  onCollapsedChange?: (collapsed: boolean) => void;
  /** The filter box. Keep it on for anything over ~10 destinations. */
  searchable?: boolean;
  defaultOpenItems?: string[];
  footerItems?: NavEntry[];
  user?: { name: string; role: string; initials: string };
  onUserClick?: () => void;
}
export function Sidebar(props: SidebarProps): JSX.Element;

export function cx(...parts: Array<string | false | null | undefined | Record<string, boolean>>): string;
