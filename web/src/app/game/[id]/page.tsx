import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { Footer } from "@/components/footer";
import { GameView } from "@/components/game-view";
import { Header } from "@/components/header";
import { SITE } from "@/config/site";

export const metadata: Metadata = { title: `Game · ${SITE.brand.name}` };

export default async function GamePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^\d{1,12}$/.test(id)) notFound();
  return (
    <div id="top">
      <Header />
      <main className="mx-auto max-w-[1000px] px-4 py-8 pb-16 sm:px-6">
        <GameView id={BigInt(id)} />
      </main>
      <Footer />
    </div>
  );
}
