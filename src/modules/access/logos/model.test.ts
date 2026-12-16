import { describe, expect, it } from "vitest";
import { isLogoPath, logoProblem, newLogoPath, readImageSize } from "./model";

// Small real pictures (made once with sharp) so the reader is tested on true files.
const IMG = {
  png: "iVBORw0KGgoAAAANSUhEUgAAAGQAAABkCAIAAAD/gAIDAAAACXBIWXMAAAPoAAAD6AG1e1JrAAABFElEQVR4nO3WwQ1CAQzDUGb5S3onpmQFLihFelInsJw0r+ede76D8ELq+VoXsAKrXySGWYEVs9q+IzEMrJiVGPYvw1hnBVbMSgybl5HOCqyY1TxipkNgxazunwUfWDErMWxeRjorsGJW84iZDoEVs7p/FnxgxazEsHkZ6azAilnNI2Y6BFbM6v5Z8IEVsxLD5mWkswIrZjWPmOkQWDGr+2fBB1bMSgybl5HOCqyY1TxipkNgxazunwUfWDErMWxeRjorsGJW84iZDoEVs7p/FnxgxazEsHkZ6azAilnNI2Y6BFbM6v5Z8IEVsxLD5mWkswIrZjWPmOkQWDGr+2fBB1bMSgybl5HOCqyY1TxipkNgtTLrA+xfTBAMEeKbAAAAAElFTkSuQmCC",
  pngWide:
    "iVBORw0KGgoAAAANSUhEUgAAAHgAAABQCAIAAABd+SbeAAAACXBIWXMAAAPoAAAD6AG1e1JrAAABHklEQVR4nO3UQW0EARTD0MEyJM1pUZZAr918VU8KAsvx836y9+8hPCi/X1EN6IDuP72N0QHdXENGNwcnHd2cRgd0cw0Z3RycdHRzGh3QzTVkdHNw0tHNaXRAN9eQ0c3BSUc3p9EB3VxDRjcHJx3dnEYHdHMNGd0cnHR0cxod0M01ZHRzcNLRzWl0QDfXkNHNwUlHN6fRAd1cQ0Y3Bycd3ZxGB3RzDRndHJx0dHMaHdDNNWR0c3DS0c1pdEA315DRzcFJRzen0QHdXENGNwcnHd2cRgd0cw0Z3RycdHRzGh3QzTVkdHNw0tHNaXRAN9eQ0c3BSUc3p9EB3VxDRjcHJx3dnEYHdHMNGd0cnHR0cxod0M01ZHRzcNLRnOmv+wEaO1NCMb3zSAAAAABJRU5ErkJggg==",
  pngTiny:
    "iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAO0lEQVRIiWNQWlVOU8QwasGq0SAqH01FSqMZrXy0qFAaLU1XjVY4SqNV5qrRVkX5aMNr1WjTsXxQt64BQxcMTDimxToAAAAASUVORK5CYII=",
  jpg: "/9j/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCABkAGQDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAP/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFgEBAQEAAAAAAAAAAAAAAAAAAAIH/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AkAhmwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//Z",
  jpgTall:
    "/9j/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCABkAFoDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAP/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFgEBAQEAAAAAAAAAAAAAAAAAAAIH/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AkAhmwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/2Q==",
  webp: "UklGRlgAAABXRUJQVlA4IEwAAACwBQCdASpkAGQAPm02mUmkIyKhIKgAgA2JaW7hc+AAfx0NlgGupvcReWAa6m9xF5YBrqb3C4AA/vci7///ow//8MP//DD+8IAAAAAA",
  webpLossless: "UklGRiQAAABXRUJQVlA4TBcAAAAvY8AYAAdQ1Yr0rv9hABLC//1SRP9TiQA=",
  webpAlpha:
    "UklGRngAAABXRUJQVlA4WAoAAAAQAAAAYwAAYwAAQUxQSBEAAAABB1DAiAgDkBD+75ci+p9KBABWUDggQAAAALAFAJ0BKmQAZAA+bTaZSaQjIqEgqACADYlpbuFz4ABja6m9xF5YBrqb3EXlgGupvcReWAaeAAD+/4NgAAAAAAA=",
};
const bytes = (k: keyof typeof IMG) => new Uint8Array(Buffer.from(IMG[k], "base64"));

const T = "d1000000-0000-4000-8000-000000000000";
const B = "d1b00000-0000-4000-8000-000000000001";

describe("readImageSize", () => {
  it("reads PNG, JPEG and every kind of WebP", () => {
    expect(readImageSize(bytes("png"))).toEqual({ type: "png", width: 100, height: 100 });
    expect(readImageSize(bytes("pngWide"))).toEqual({ type: "png", width: 120, height: 80 });
    expect(readImageSize(bytes("jpg"))).toEqual({ type: "jpg", width: 100, height: 100 });
    expect(readImageSize(bytes("jpgTall"))).toEqual({ type: "jpg", width: 90, height: 100 });
    expect(readImageSize(bytes("webp"))).toEqual({ type: "webp", width: 100, height: 100 });
    expect(readImageSize(bytes("webpLossless"))).toEqual({ type: "webp", width: 100, height: 100 });
    expect(readImageSize(bytes("webpAlpha"))).toEqual({ type: "webp", width: 100, height: 100 });
  });

  it("refuses anything else", () => {
    expect(readImageSize(new TextEncoder().encode("<svg></svg>"))).toBeNull();
    expect(readImageSize(new Uint8Array([0xff, 0xd8, 0x00, 0x00]))).toBeNull();
    expect(readImageSize(new Uint8Array())).toBeNull();
  });
});

describe("logoProblem", () => {
  it("accepts a square picture", () => {
    expect(logoProblem(bytes("png"))).toEqual({ problem: null, type: "png" });
    expect(logoProblem(bytes("webp"))).toEqual({ problem: null, type: "webp" });
  });

  it("says why a file cannot be a logo", () => {
    expect(logoProblem(bytes("pngWide")).problem).toBe("logo_square");
    expect(logoProblem(bytes("jpgTall")).problem).toBe("logo_square");
    expect(logoProblem(bytes("pngTiny")).problem).toBe("logo_small");
    expect(logoProblem(new TextEncoder().encode("GIF89a")).problem).toBe("logo_type");
    expect(logoProblem(new Uint8Array()).problem).toBe("logo_unreadable");
    expect(logoProblem(new Uint8Array(512 * 1024 + 1)).problem).toBe("logo_size");
  });
});

describe("logo paths", () => {
  it("puts each logo in its own folder, as the database requires", () => {
    const c = newLogoPath(T, "company", null, "png", "AbCdEfGh1234");
    const l = newLogoPath(T, "location", B, "webp", "AbCdEfGh1234");
    expect(c).toBe(`${T}/company/AbCdEfGh1234.png`);
    expect(l).toBe(`${T}/locations/${B}/AbCdEfGh1234.webp`);
    expect(isLogoPath(c) && isLogoPath(l)).toBe(true);
  });

  it("refuses any other path", () => {
    expect(isLogoPath(`${T}/company/../x.png`)).toBe(false);
    expect(isLogoPath(`${T}/company/short.png`)).toBe(false);
    expect(isLogoPath(`${T}/staff/AbCdEfGh1234.png`)).toBe(false);
    expect(isLogoPath(`${T}/company/AbCdEfGh1234.svg`)).toBe(false);
  });
});
