// Standard 6.1 §13.3 A27: fonts are self-hosted through next/font, only the weights in use
// (DL-3620). Inter (one variable file) is the product font (Ibrahim, 23 Nov); DM Sans 500 and 700
// draw the wordmark only. next/font preloads them and sizes the fallback so text does not jump.
import localFont from "next/font/local";

export const inter = localFont({
  src: "./fonts/Inter-Variable-latin.woff2",
  weight: "100 900",
  style: "normal",
  display: "swap",
  variable: "--font-inter",
  fallback: ["system-ui", "-apple-system", "Segoe UI", "sans-serif"],
});

export const dmSans = localFont({
  src: [
    { path: "./fonts/DMSans-Medium-latin.woff2", weight: "500", style: "normal" },
    { path: "./fonts/DMSans-Bold-latin.woff2", weight: "700", style: "normal" },
  ],
  display: "swap",
  variable: "--font-dm-sans",
  preload: false,
  fallback: ["system-ui", "sans-serif"],
});
