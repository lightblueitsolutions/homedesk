/**
 * The HomeDesk mark. A plain picture: next/image can do nothing for a drawing (SVG), and its code, 10 KB,
 * came to every page for this one picture (DL-5751).
 */
export function BrandMark({
  size,
  alt = "",
  when = "lazy",
}: {
  size: number;
  alt?: string;
  /** "first" for the mark that is the picture of its page, "eager" for one that shows at once. */
  when?: "lazy" | "eager" | "first";
}) {
  return (
    // eslint-disable-next-line @next/next/no-img-element -- see above
    <img
      src="/brand/homedesk-mark.svg"
      alt={alt}
      width={size}
      height={size}
      decoding="async"
      loading={when === "lazy" ? "lazy" : "eager"}
      fetchPriority={when === "first" ? "high" : undefined}
    />
  );
}
