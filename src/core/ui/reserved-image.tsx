"use client";

import { useCallback, useState, type CSSProperties } from "react";
import "./feel.css";

/**
 * An image that never moves the page and fades in (standard 8.1 sections 25.2 and 25.3).
 *
 * - Its space is fixed before it loads: give `width` and `height`, or `aspectRatio` (with an
 *   optional `width`, default full width).
 * - Until it loads, the space shows `placeholder` (a tiny 20 to 40 px picture, as a data: link,
 *   shown blurred) or `color` (its main colour), or a neutral grey.
 * - It then cross-fades to the full picture in 250 ms.
 * - Below-the-fold images load lazily; pass `priority` for the one picture at the top of a page.
 * - `sizes` and `srcSet` let the browser pick a smaller file on phones.
 *
 * Works for any address (stored files, signed links, logos). For our own static files Next.js
 * already serves WebP/AVIF through next/image; stored photos keep the format they were saved in.
 */
export interface ReservedImageProps {
  src: string;
  alt: string;
  width?: number | string;
  height?: number | string;
  /** For example "4 / 3" or 1. Used when `height` is not given. */
  aspectRatio?: string | number;
  placeholder?: string;
  color?: string;
  priority?: boolean;
  sizes?: string;
  srcSet?: string;
  fit?: "cover" | "contain";
  round?: boolean;
  className?: string;
  style?: CSSProperties;
  onLoad?: () => void;
}

const px = (v: number | string | undefined) => (typeof v === "number" ? `${v}px` : v);

export function ReservedImage({
  src,
  alt,
  width,
  height,
  aspectRatio,
  placeholder,
  color,
  priority = false,
  sizes,
  srcSet,
  fit = "cover",
  round = false,
  className,
  style,
  onLoad,
}: ReservedImageProps) {
  const [loaded, setLoaded] = useState(false);
  // A new picture starts hidden again (adjusting state while drawing, as React recommends).
  const [shown, setShown] = useState(src);
  if (shown !== src) {
    setShown(src);
    setLoaded(false);
  }

  // A picture already in the browser's memory can finish before React is listening.
  const seeIfReady = useCallback((el: HTMLImageElement | null) => {
    if (el && el.complete && el.naturalWidth > 0) setLoaded(true);
  }, []);

  const box: CSSProperties = {
    width: px(width) ?? "100%",
    height: height !== undefined ? px(height) : undefined,
    aspectRatio: height === undefined ? String(aspectRatio ?? "4 / 3") : undefined,
    backgroundColor: color,
    ...style,
  };

  return (
    <span
      className={`hd-rimg${round ? " hd-rimg--round" : ""}${className ? ` ${className}` : ""}`}
      data-state={loaded ? "loaded" : "loading"}
      style={box}
    >
      {placeholder ? (
        <span
          aria-hidden="true"
          className="hd-rimg__blur"
          style={{ backgroundImage: `url("${placeholder}")` }}
        />
      ) : null}
      {/* eslint-disable-next-line @next/next/no-img-element -- stored files and signed links; size is fixed by the box */}
      <img
        ref={seeIfReady}
        className="hd-rimg__img"
        src={src}
        srcSet={srcSet}
        sizes={sizes}
        alt={alt}
        loading={priority ? "eager" : "lazy"}
        decoding="async"
        fetchPriority={priority ? "high" : undefined}
        style={{ objectFit: fit }}
        onLoad={() => {
          setLoaded(true);
          onLoad?.();
        }}
        onError={() => setLoaded(false)}
      />
    </span>
  );
}
