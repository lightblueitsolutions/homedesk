import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { useState } from "react";
import { PhoneInput } from "./PhoneInput";

function Harness({
  initial = "",
  code = "+91",
  onValue = () => undefined,
}: {
  initial?: string;
  code?: string;
  onValue?: (v: string) => void;
}) {
  const [v, setV] = useState(initial);
  return (
    <PhoneInput
      aria-label="Mobile"
      value={v}
      defaultCode={code}
      onChange={(next) => {
        setV(next);
        onValue(next);
      }}
    />
  );
}

describe("the shared phone box (standard 12.4)", () => {
  it("shows the company's code as a locked prefix and gives a +country number", () => {
    const onValue = vi.fn();
    render(<Harness onValue={onValue} />);
    expect(screen.getByTestId("phone-prefix").textContent).toBe("+91");
    fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "98470 12345" } });
    expect(onValue).toHaveBeenLastCalledWith("+919847012345");
    expect((screen.getByLabelText("Mobile") as HTMLInputElement).value).toBe("9847012345");
  });

  it("shows the code saved with a number when editing", () => {
    render(<Harness initial="+447911123456" />);
    expect(screen.getByTestId("phone-prefix").textContent).toBe("+44");
    expect((screen.getByLabelText("Mobile") as HTMLInputElement).value).toBe("7911123456");
  });

  it("changes country from a searchable list", () => {
    const onValue = vi.fn();
    render(<Harness onValue={onValue} />);
    fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "501234567" } });
    fireEvent.click(screen.getByRole("button", { name: "Change country" }));
    fireEvent.change(screen.getByLabelText("Search country or code"), { target: { value: "971" } });
    fireEvent.click(screen.getByRole("button", { name: /\+971/ }));
    expect(screen.getByTestId("phone-prefix").textContent).toBe("+971");
    expect(onValue).toHaveBeenLastCalledWith("+971501234567");
    expect(screen.queryByLabelText("Search country or code")).toBeNull();
  });

  it("keeps the picked country while a number is typed digit by digit", () => {
    const onValue = vi.fn();
    render(<Harness onValue={onValue} />);
    fireEvent.click(screen.getByRole("button", { name: "Change country" }));
    fireEvent.change(screen.getByLabelText("Search country or code"), { target: { value: "44" } });
    fireEvent.click(screen.getAllByRole("button", { name: /\+44/ })[0]!);
    const box = screen.getByLabelText("Mobile") as HTMLInputElement;
    let typed = "";
    for (const digit of "7911123456") {
      typed += digit;
      fireEvent.change(box, { target: { value: typed } });
      expect(screen.getByTestId("phone-prefix").textContent).toBe("+44");
    }
    expect(onValue).toHaveBeenLastCalledWith("+447911123456");
    expect(box.value).toBe("7911123456");
  });

  it.each([
    ["+48", "482345678", "+48482345678"],
    ["+1", "2015550123", "+12015550123"],
    ["+971", "501234567", "+971501234567"],
  ])("never drops digits of a %s number typed one by one", (pick, digits, want) => {
    const onValue = vi.fn();
    render(<Harness onValue={onValue} />);
    fireEvent.click(screen.getByRole("button", { name: "Change country" }));
    fireEvent.change(screen.getByLabelText("Search country or code"), {
      target: { value: pick.slice(1) },
    });
    fireEvent.click(screen.getAllByRole("button", { name: new RegExp(`\\${pick}\\b`) })[0]!);
    const box = screen.getByLabelText("Mobile") as HTMLInputElement;
    let typed = "";
    for (const digit of digits) {
      typed += digit;
      fireEvent.change(box, { target: { value: typed } });
      expect(box.value).toBe(typed);
      expect(screen.getByTestId("phone-prefix").textContent).toBe(pick);
    }
    expect(onValue).toHaveBeenLastCalledWith(want);
  });

  it("takes a whole number pasted with its own code", () => {
    const onValue = vi.fn();
    render(<Harness onValue={onValue} />);
    fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "+44 7911 123456" } });
    expect(onValue).toHaveBeenLastCalledWith("+447911123456");
    expect(screen.getByTestId("phone-prefix").textContent).toBe("+44");
  });

  it("has no change control when disabled", () => {
    const { container } = render(
      <PhoneInput value="+919847012345" defaultCode="+91" disabled onChange={() => undefined} />,
    );
    expect(container.querySelector("input")).not.toBeNull();
    expect(screen.queryByRole("button", { name: "Change country" })).toBeNull();
  });
});
