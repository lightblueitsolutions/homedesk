// bidi-js ships no types. Only what the PDF writer uses (src/modules/reports/files/pdf/text.ts).
declare module "bidi-js" {
  export interface BidiTools {
    getEmbeddingLevels(
      text: string,
      baseDirection?: "ltr" | "rtl" | "auto",
    ): { levels: Uint8Array; paragraphs: { start: number; end: number; level: number }[] };
  }
  export default function bidiFactory(): BidiTools;
}
