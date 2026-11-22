import { notFound } from "next/navigation";
import { ComponentsGallery } from "./Gallery";

// A reference page for builders. Hidden on the live production address.
export default function ComponentsPage() {
  if (process.env.VERCEL_ENV === "production") notFound();
  return <ComponentsGallery />;
}
