import type { Metadata } from "next";
import { Bullets, DocLayout, type DocSection } from "@/components/doc-layout";
import { ELYSIUM, SITE } from "@/config/site";
import { explorerAddress } from "@/lib/chain";

export const metadata: Metadata = { title: `Docs · ${SITE.brand.name}` };

function A({ address }: { address?: string }) {
  if (!address) return <span className="num text-[12px] text-dim">at launch</span>;
  return (
    <a href={explorerAddress(address)} target="_blank" rel="noreferrer" className="num break-all text-[12px] text-sea hover:underline">
      {address} ↗
    </a>
  );
}

export default function Docs() {
  const t = SITE.brand.ticker;
  const sections: DocSection[] = [
    {
      id: "what",
      title: "What Flip is",
      body: (
        <p>
          Flip is a head-to-head coin flip on Elysium (chain {ELYSIUM.id}). One player opens a game with a HYPE stake, another matches it and calls heads or tails, and the winner takes
          the pot minus a small cut. There&apos;s no house to play against and no server deciding the result: the coin comes from both players&apos; random values.
        </p>
      ),
    },
    {
      id: "play",
      title: "How a game goes",
      body: (
        <Bullets
          items={[
            <>The maker picks a stake and a reveal window (how long they&apos;ll have to reveal once someone joins). Their wallet signs a message, for free, that becomes their hidden secret; only its hash goes on-chain.</>,
            <>A taker matches the stake and calls heads or tails. The site adds a random seed for them.</>,
            <>The maker presses Reveal. The contract checks the secret against the hash and computes the coin. The winner is paid in the same transaction.</>,
            <>If the maker doesn&apos;t reveal in time, anyone can settle the game and the taker gets the whole pot (minus the cut).</>,
          ]}
        />
      ),
    },
    {
      id: "fair",
      title: "Why nobody can rig it",
      body: (
        <Bullets
          items={[
            <>The coin is the lowest bit of keccak256(secret, seed). The maker fixed the secret before seeing the seed; the taker chose the seed without knowing the secret.</>,
            <>Once a taker joins, the maker can work out the result, but it doesn&apos;t help them: not revealing a loss hands the taker the pot anyway.</>,
            <>A maker can&apos;t dodge a join by cancelling at the last second: a cancel takes effect 2 minutes later and the game stays joinable until then.</>,
            <>Each secret can be used once, so a revealed secret can&apos;t make a later game predictable. Every settled game shows its secret and seed so you can recompute the coin.</>,
          ]}
        />
      ),
    },
    {
      id: "secret",
      title: "Your secret",
      body: (
        <p>
          The site makes your secret from your wallet&apos;s signature of a fixed message (it names the game number and the contract). Wallets sign the same message the same way every time,
          so you can reveal from any browser with the same wallet; the site also keeps a copy in this browser. Smart-contract wallets may sign differently each time: with those, reveal from
          the browser you opened the game in.
        </p>
      ),
    },
    {
      id: "token",
      title: `The cut and $${t}`,
      body: (
        <p>
          Each settled game sends a cut of the pot (2.5% at launch, capped at 5% in the contract) to the fee vault. After ${t} launches, the vault&apos;s treasury is a buyback-and-burn
          vault that buys ${t} in its Montra pool and sends every token it buys to the burn address. Cancelled games pay no cut.
        </p>
      ),
    },
    {
      id: "rules",
      title: "Play responsibly",
      body: <p>Flip is a game of chance: you can lose your whole stake. It&apos;s for adults, and only where playing for crypto is legal for you. Only stake what you can afford to lose.</p>,
    },
    {
      id: "contracts",
      title: "Contracts & addresses",
      body: (
        <div className="space-y-2">
          {[
            ["Flip game", SITE.addresses.game],
            ["Fee vault", SITE.addresses.feeVault],
            ["Buyback & burn vault", SITE.addresses.burnVault],
            [`$${t} token`, SITE.addresses.token],
          ].map(([k, v]) => (
            <div key={k} className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-1 border-b border-line pb-2">
              <span className="text-text">{k}</span>
              <A address={v || undefined} />
            </div>
          ))}
        </div>
      ),
    },
    {
      id: "devs",
      title: "For developers",
      body: (
        <p>
          Read games with <span className="num">gameCount()</span>, <span className="num">getGame(id)</span>, <span className="num">gamesMadeBy(a)</span> and{" "}
          <span className="num">gamesJoinedBy(a)</span>. A commitment is <span className="num">commitOf(maker, secret)</span>; the coin is <span className="num">coinFor(secret, seed)</span>.
          Events: <span className="num">GameCreated</span>, <span className="num">GameJoined</span>, <span className="num">Revealed</span>, <span className="num">GameSettled</span>.
        </p>
      ),
    },
  ];
  return (
    <DocLayout
      label="Docs"
      title={`How ${SITE.brand.name} works`}
      summary={<p>Two players, one pot: the maker hides a secret, the taker calls the coin, and the result comes from both.</p>}
      sections={sections}
    />
  );
}
