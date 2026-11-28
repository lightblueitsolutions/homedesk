import {
  Award,
  Banknote,
  BookUser,
  Calculator,
  CalendarCheck,
  CalendarClock,
  ChartColumn,
  ClipboardList,
  CloudOff,
  Coins,
  Contact,
  CreditCard,
  HandCoins,
  History,
  House,
  IdCard,
  Landmark,
  LayoutList,
  ListChecks,
  MessageSquareWarning,
  Megaphone,
  ScrollText,
  SquarePlus,
  Star,
  Target,
  Ticket,
  Trash2,
  Truck,
  Upload,
  Users,
  Wallet,
  type LucideIcon,
} from "lucide-react";
import type { ReactNode } from "react";
import { Icon, type IconName } from "@/core/ui";
import { RAIL_ICON } from "@/core/nav/rail";

const ICONS: Record<string, LucideIcon> = {
  Award,
  Banknote,
  BookUser,
  Calculator,
  CalendarCheck,
  CalendarClock,
  ChartColumn,
  ClipboardList,
  CloudOff,
  Coins,
  Contact,
  CreditCard,
  HandCoins,
  History,
  House,
  IdCard,
  Landmark,
  LayoutList,
  ListChecks,
  MessageSquareWarning,
  Megaphone,
  ScrollText,
  SquarePlus,
  Star,
  Target,
  Ticket,
  Trash2,
  Truck,
  Upload,
  Users,
  Wallet,
};

/** The menu row's icon: the rail's own pick when it has one, else the module's. */
export function railIcon(itemId: string, moduleIcon: string): ReactNode {
  const Lucide = ICONS[RAIL_ICON[itemId] ?? ""];
  if (Lucide) return <Lucide size={20} strokeWidth={1.9} aria-hidden="true" />;
  return <Icon name={moduleIcon as IconName} />;
}
