"use client";

// The single place the app touches the design system bundle. Every screen imports its
// components from "@/core/ui", never from the bundle directly (Playbook 12.1).
import "./react-global";
import "./ds/bundle.js";
import type * as DS from "./ds/types";
import { liftPageHeader } from "./LiftedPageHeader";
import { withDialogA11y } from "./dialog-a11y";

const HD = (globalThis as unknown as { HomeDesk: Record<string, unknown> }).HomeDesk;

export const Sidebar = HD.Sidebar as typeof DS.Sidebar;
// The page title also shows in the office top bar (DL-2011).
export const PageHeader = liftPageHeader(HD.PageHeader as typeof DS.PageHeader);
export type { LiftedPageHeaderProps } from "./LiftedPageHeader";
export const Button = HD.Button as typeof DS.Button;
export const Badge = HD.Badge as typeof DS.Badge;
export const Count = HD.Count as typeof DS.Count;
export const Field = HD.Field as typeof DS.Field;
export const Input = HD.Input as typeof DS.Input;
export const Select = HD.Select as typeof DS.Select;
export const Card = HD.Card as typeof DS.Card;
export const StatTile = HD.StatTile as typeof DS.StatTile;
export const DataTable = HD.DataTable as typeof DS.DataTable;
export const Tabs = HD.Tabs as typeof DS.Tabs;
export const StageTrack = HD.StageTrack as typeof DS.StageTrack;
// Escape, focus kept inside, focus returned, named by its title (standard 6.1 section 9.11).
export const Dialog = withDialogA11y(HD.Dialog as typeof DS.Dialog) as typeof DS.Dialog;
export const Icon = HD.Icon as typeof DS.Icon;
export const cx = HD.cx as typeof DS.cx;

export type { IconName, NavEntry, Column, Tone } from "./ds/types";

export { Toggle, ToggleList, RowToggle, SelectAllToggle } from "./toggle";
export type { ToggleProps, ToggleListItem } from "./toggle";
export { SectionSave } from "./section-save";
