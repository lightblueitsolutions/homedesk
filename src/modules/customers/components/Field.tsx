"use client";

import {
  Children,
  cloneElement,
  isValidElement,
  useId,
  type ComponentProps,
  type ReactElement,
} from "react";
import { Field as DsField } from "@/core/ui";

/**
 * The design-system field, with its label tied to the control inside it (the label's "for" and the
 * control's id), so screen readers and the accessibility gate find every label.
 */
export function Field(props: ComponentProps<typeof DsField>) {
  const auto = useId();
  const child = Children.only(props.children);
  const childId = isValidElement(child) ? (child.props as { id?: string }).id : undefined;
  const id = props.id ?? childId ?? auto;
  return (
    <DsField {...props} id={id}>
      {isValidElement(child) ? cloneElement(child as ReactElement<{ id?: string }>, { id }) : child}
    </DsField>
  );
}
