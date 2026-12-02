import { Contracts } from "@/components/contracts";
import { CreateGame } from "@/components/create-game";
import { Footer } from "@/components/footer";
import { Header } from "@/components/header";
import { Lobby } from "@/components/lobby";
import { Mine } from "@/components/mine";
import { Stats } from "@/components/stats";
import { SITE } from "@/config/site";

export default function Home() {
  return (
    <div id="top">
      <Header />
      <main className="mx-auto max-w-[1240px] space-y-4 px-4 pb-16 sm:px-6">
        <div className="py-8 sm:py-12">
          <span className="label !text-sea">Head-to-head coin flips on Elysium mainnet</span>
          <h1 className="mt-3 max-w-[900px] text-[32px] font-semibold leading-[1.08] tracking-tight sm:text-[48px]">
            Call it. <span className="text-gold">Nobody can rig the coin.</span>
          </h1>
          <p className="mt-4 max-w-[700px] text-[15px] leading-relaxed text-soft">
            Two players, one HYPE pot. The maker locks in a hidden secret, the taker calls heads or tails with a random seed of their own, and the coin comes from both, so neither side
            can steer it. A cut of every pot buys and burns ${SITE.brand.ticker}.
          </p>
          <p className="mt-2 max-w-[700px] text-[12.5px] text-muted">For adults, and only where playing for crypto is legal for you. Only stake what you can afford to lose.</p>
        </div>
        <Stats />
        <CreateGame />
        <Lobby />
        <Mine />
        <Contracts />
      </main>
      <Footer />
    </div>
  );
}
