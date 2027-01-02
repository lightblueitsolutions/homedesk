import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { AddressSetupProvider } from "@/core/address/AddressSetup";
import { BranchForm } from "./BranchForm";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const open = (props: Partial<Parameters<typeof BranchForm>[0]> = {}) =>
  render(
    <AddressSetupProvider
      catalogue={
        {
          countries: [
            {
              code: "XX",
              name: "Exampleland",
              hasStates: false,
              postalPattern: null,
              postalExample: null,
            },
          ],
          states: [],
        } as never
      }
      defaults={{ countryCode: "XX", stateCode: "" }}
    >
      <BranchForm
        initial={null}
        isOwner
        mayChooseInCharge
        defaultTradeName="Demo"
        parents={[]}
        workspaces={[]}
        managerCandidates={[]}
        staff={[]}
        save={vi.fn()}
        phoneCode="+91"
        {...props}
      />
    </AddressSetupProvider>,
  );
const box = (name: RegExp) => screen.getByRole("textbox", { name }) as HTMLInputElement;
const type = (name: RegExp, value: string) => fireEvent.change(box(name), { target: { value } });

describe("the short name on the location form (DL-5864)", () => {
  it("follows the name of a new location until somebody types one", () => {
    open();
    type(/^Branch name/, "North Marrow Service Centre");
    expect(box(/^Short name/).value).toBe("North Marrow Se");
    type(/^Short name/, "NKSC");
    type(/^Branch name/, "North Marrow Centre");
    expect(box(/^Short name/).value).toBe("NKSC");
  });
  it("saves what the box shows, also when an old one was emptied first", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { branch_id: "b1" } }));
    const old = {
      id: "b1",
      name: "North Marrow",
      shortName: "NM",
      tradeName: "Demo",
      typeLabel: "Shop",
      parentBranchId: null,
      mapLink: "",
      phone: "",
      googleReviewLink: "",
      isActive: true,
      inChargeStaffId: null,
      branchCode: "01",
      contactEmail: "",
      headStaffId: null,
      latitude: null,
      longitude: null,
      addressParts: {
        line1: "1 Road",
        line2: "",
        line3: "",
        city: "Town",
        stateCode: "",
        countryCode: "XX",
        postalCode: "",
      },
      workspaceIds: [],
      managers: [],
      inChargeCan: [],
    } as unknown as Parameters<typeof BranchForm>[0]["initial"];
    const { container } = open({ initial: old, save: save as never });
    type(/^Short name/, "");
    type(/^Branch name/, "South Marrow");
    expect(box(/^Short name/).value).toBe("South Marrow");
    fireEvent.submit(container.querySelector("form")!);
    await waitFor(() => expect(save).toHaveBeenCalled());
    expect((save.mock.calls as unknown[][])[0]![0]).toMatchObject({ shortName: "South Marrow" });
  });
  it("takes 15 characters at most", () => {
    open();
    expect(box(/^Short name/).maxLength).toBe(15);
  });
  it("is closed to a manager of the location, as the name is", async () => {
    open({ isOwner: false });
    await waitFor(() => expect(box(/^Short name/).disabled).toBe(true));
  });
});
