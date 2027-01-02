import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { AddressSetupProvider } from "@/core/address/AddressSetup";
import { CustomersProvider, sampleViewer } from "@/modules/customers/components/CustomersProvider";
import { EditRequestDialog, type RequestPatch } from "./components/EditRequest";

// Changing what an order asks for after it was written down (DL-5419).
const catalogue = {
  countries: [
    {
      code: "IN",
      name: "India",
      dialCode: "+91",
      postalPattern: "^[0-9]{6}$",
      postalExample: "560001",
      postalLabel: "pin_code",
      hasStates: false,
    },
  ],
  states: [],
};
const show = (over: Partial<React.ComponentProps<typeof EditRequestDialog>> = {}) => {
  const onSave = vi.fn<(p: RequestPatch) => Promise<void>>(async () => {});
  render(
    <AddressSetupProvider
      catalogue={catalogue as never}
      defaults={{ countryCode: "IN", stateCode: "" }}
    >
      <CustomersProvider viewer={sampleViewer}>
        <EditRequestDialog
          request={{
            needs: "Quick entry",
            on: "2026-11-20",
            window: null,
            addressId: null,
            landmark: null,
          }}
          addresses={[]}
          today="2026-11-23"
          isDone={false}
          errors={[]}
          onClose={() => {}}
          onSave={onSave}
          {...over}
        />
      </CustomersProvider>
    </AddressSetupProvider>,
  );
  return onSave;
};
const save = async () => fireEvent.click(await screen.findByRole("button", { name: "Save" }));
const type = (label: RegExp | string, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });

describe("edit the request of an order", () => {
  it("sends only what was changed, so an order whose day has passed can still be corrected", async () => {
    const onSave = show();
    type(/^What is needed/, "Two boxes");
    type(/^Time window/, "4 to 6 PM");
    await save();
    await waitFor(() => expect(onSave).toHaveBeenCalledTimes(1));
    expect(onSave.mock.calls[0]![0]).toEqual({ needsText: "Two boxes", window: "4 to 6 PM" });
  });

  it("does not save an empty need, or a new day outside today to 14 days ahead", async () => {
    const onSave = show();
    type(/^What is needed/, "  ");
    await save();
    expect(screen.getByText("Write what is needed.")).toBeTruthy();
    type(/^What is needed/, "Two boxes");
    type(/^Requested for/, "2026-11-22");
    await save();
    type(/^Requested for/, "2026-12-08");
    await save();
    expect(onSave).not.toHaveBeenCalled();
  });

  it("adds a new address to an order that has none", async () => {
    const onSave = show();
    fireEvent.change(screen.getByRole("combobox", { name: "Address" }), {
      target: { value: "new" },
    });
    await save();
    expect(onSave).not.toHaveBeenCalled();
    type(/^Address line 1/, "12 Lake Road");
    type(/^City/, "Bengaluru");
    type(/^PIN code/i, "560001");
    await save();
    await waitFor(() => expect(onSave).toHaveBeenCalledTimes(1));
    expect(onSave.mock.calls[0]![0]).toEqual({
      newAddress: expect.objectContaining({
        address_line1: "12 Lake Road",
        city: "Bengaluru",
        pin_code: "560001",
      }),
    });
  });

  it("switches to another saved address of the customer", async () => {
    const onSave = show({
      request: { needs: "Box", on: "2026-11-23", window: null, addressId: "a1", landmark: null },
      addresses: [
        { id: "a1", text: "1 First Street" },
        { id: "a2", text: "2 Second Street" },
      ],
    });
    fireEvent.change(screen.getByRole("combobox", { name: "Address" }), {
      target: { value: "a2" },
    });
    await save();
    // The person is told what a move leaves behind.
    expect(screen.getByText(/exact point of the old address do not go along/)).toBeTruthy();
    await waitFor(() =>
      expect(onSave).toHaveBeenCalledWith(
        { addressId: "a2" },
        { needs: "Box", on: "2026-11-23", window: null, addressId: "a1", landmark: null },
      ),
    );
  });

  it("keeps what it was opened with when the page behind is read again", async () => {
    const onSave = vi.fn(async () => {});
    const at = (addressId: string) => (
      <AddressSetupProvider
        catalogue={catalogue as never}
        defaults={{ countryCode: "IN", stateCode: "" }}
      >
        <CustomersProvider viewer={sampleViewer}>
          <EditRequestDialog
            request={{ needs: "Box", on: "2026-11-23", window: null, addressId, landmark: null }}
            addresses={[
              { id: "a1", text: "1 First Street" },
              { id: "a2", text: "2 Second Street" },
            ]}
            today="2026-11-23"
            isDone={false}
            errors={[]}
            onClose={() => {}}
            onSave={onSave}
          />
        </CustomersProvider>
      </AddressSetupProvider>
    );
    const { rerender } = render(at("a1"));
    type(/^What is needed/, "Two boxes");
    rerender(at("a2"));
    await save();
    await waitFor(() =>
      expect(onSave).toHaveBeenCalledWith(
        { needsText: "Two boxes" },
        expect.objectContaining({ addressId: "a1" }),
      ),
    );
  });

  it("does not offer the address when the order has one this person may not see", () => {
    show({ isAddressHidden: true });
    expect(screen.queryByRole("combobox", { name: "Address" })).toBeNull();
  });

  it("leaves the day alone once the order is completed", () => {
    show({ isDone: true });
    expect(screen.queryByLabelText(/^Requested for/)).toBeNull();
  });

  it("leaves the day and the time of a booked slot to the appointment card", () => {
    show({ hasSlot: true });
    expect(screen.queryByLabelText(/^Requested for/)).toBeNull();
    expect(screen.queryByLabelText(/^Time window/)).toBeNull();
    expect(screen.getByText(/Change it under Appointment/)).toBeTruthy();
  });

  it("has nothing to save until something changed", () => {
    show();
    expect(screen.getByRole("button", { name: "Save" })).toHaveProperty("disabled", true);
  });
});
