import { Customer360 } from "@/modules/customers/components/Customer360";

export default async function CustomerPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  return <Customer360 id={id} />;
}
