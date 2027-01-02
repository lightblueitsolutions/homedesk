import { afterEach, describe, expect, it, vi } from "vitest";
import { fitPhoto } from "./fit-photo";

const MB = 1024 * 1024;
const file = (mb: number, type = "image/heic", name = "IMG_1.HEIC") => {
  const f = new File(["x"], name, { type });
  Object.defineProperty(f, "size", { value: mb * MB });
  return f;
};
/** A browser that can draw a 4000 x 3000 photo; each quality gives its own size. */
function browser(sizes: number[]) {
  const made: { width: number; height: number }[] = [];
  const left = [...sizes];
  vi.stubGlobal(
    "createImageBitmap",
    vi.fn(async () => ({ width: 4000, height: 3000, close: () => undefined })),
  );
  const real = document.createElement.bind(document);
  vi.spyOn(document, "createElement").mockImplementation(((tag: string) => {
    if (tag !== "canvas") return real(tag);
    const canvas = {
      width: 0,
      height: 0,
      getContext: () => ({ fillRect: () => undefined, drawImage: () => undefined }),
      toBlob: (done: (b: Blob | null) => void) => {
        const b = new Blob(["y"], { type: "image/jpeg" });
        Object.defineProperty(b, "size", { value: (left.shift() ?? 1) * MB });
        done(b);
      },
    };
    made.push(canvas);
    return canvas;
  }) as never);
  return made;
}

describe("a photo that is too big for a store is made smaller (DL-6230)", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("draws a big photo again, at most 2000 dots wide, as JPEG", async () => {
    const made = browser([0.8]);
    const out = await fitPhoto(file(9));
    expect(out.type).toBe("image/jpeg");
    expect(out.name).toBe("IMG_1.jpg");
    expect(made[0]).toMatchObject({ width: 2000, height: 1500 });
  });

  it("leaves a small photo and a paper as they are", async () => {
    browser([0.1]);
    const small = file(1.5);
    const paper = file(9, "application/pdf", "bill.pdf");
    expect(await fitPhoto(small)).toBe(small);
    expect(await fitPhoto(paper)).toBe(paper);
  });

  it("gives the file back when this browser cannot open it", async () => {
    vi.stubGlobal("createImageBitmap", vi.fn().mockRejectedValue(new Error("no")));
    const big = file(9);
    expect(await fitPhoto(big)).toBe(big);
  });

  it("gives the file back when no quality is small enough", async () => {
    browser([7, 6, 5.5]);
    const big = file(9);
    expect(await fitPhoto(big)).toBe(big);
  });
});
