"use client";

import Link from "next/link";
import { useState } from "react";
import { parseEther } from "viem";
import { useAccount, useBalance } from "wagmi";
import { ELYSIUM, IS_LIVE, SITE } from "@/config/site";
import { useFlip } from "@/lib/actions";
import { explorerTx } from "@/lib/chain";
import { amount as fmt } from "@/lib/format";
import { payoutFor, useSettings } from "@/lib/flip";
import { Section } from "./ui";

const chip = (on: boolean) => `chip ${on ? "border-gold/60 text-gold" : "text-muted"}`;

/** Open a game: a stake and how long you'll have to reveal once someone joins. */
export function CreateGame() {
  const { address } = useAccount();
  const { cutBps, minStake } = useSettings();
  const bal = useBalance({ address, chainId: ELYSIUM.id, query: { enabled: !!address, refetchInterval: 15_000 } }).data?.value;
  const [amt, setAmt] = useState<string>(SITE.stakes[1]);
  const [hours, setHours] = useState<number>(SITE.revealHours[0]);
  const a = useFlip();
  let stake = 0n;
  try {
    stake = amt ? parseEther(amt) : 0n;
  } catch {
    stake = 0n;
  }
  const tooSmall = minStake != null && stake > 0n && stake < minStake;
  const tooMuch = bal != null && stake > bal;
  const ready = IS_LIVE && stake > 0n && !tooSmall && !tooMuch && !a.busy;

  return (
    <Section id="play" index="01" title="Open a game">
      <div className="grid gap-5 lg:grid-cols-[1.1fr_1fr]">
        <div className="space-y-4">
          <div>
            <span className="label">Stake (HYPE)</span>
            <div className="mt-2 flex flex-wrap items-center gap-1.5">
              {SITE.stakes.map((s) => (
                <button key={s} onClick={() => setAmt(s)} className={chip(amt === s)}>
                  {s}
                </button>
              ))}
              <input
                value={amt}
                onChange={(e) => setAmt(e.target.value.replace(/[^0-9.]/g, ""))}
                inputMode="decimal"
                aria-label="stake"
                className="num h-6 w-24 border border-line bg-panel-2 px-2 text-[12px] outline-none focus:border-gold/60"
              />
            </div>
            <p className="num mt-1.5 text-[11.5px] text-muted">
              {bal != null ? `You hold ${fmt(bal)} HYPE` : "Connect a wallet to play"}
              {minStake != null && ` · minimum ${fmt(minStake)}`}
            </p>
            {tooSmall && <p className="num mt-1 text-[11.5px] text-amber">Below the minimum stake.</p>}
            {tooMuch && <p className="num mt-1 text-[11.5px] text-amber">More than you hold.</p>}
          </div>
          <div>
            <span className="label">Once someone joins, you have this long to reveal</span>
            <div className="mt-2 flex flex-wrap gap-1.5">
              {SITE.revealHours.map((h) => (
                <button key={h} onClick={() => setHours(h)} className={chip(hours === h)}>
                  {h} hour{h > 1 ? "s" : ""}
                </button>
              ))}
            </div>
            <p className="mt-2 text-[12.5px] leading-relaxed text-muted">
              If you don&apos;t reveal in time you forfeit and the other player takes the pot. Keep the site open, or come back and press Reveal.
            </p>
          </div>
        </div>
        <div className="space-y-3">
          <div className="num border border-line bg-panel-2 px-3.5 py-3 text-[12px] leading-relaxed text-muted">
            {stake > 0n && (
              <span className="text-soft">
                Pot {fmt(2n * stake)} HYPE · winner gets <b className="text-gold">{fmt(payoutFor(stake, cutBps))}</b> HYPE
                <br />
              </span>
            )}
            {(cutBps / 100).toLocaleString("en-US")}% of each pot goes to the fee vault to buy and burn ${SITE.brand.ticker}. Cancelled games cost nothing.
            <br />
            Your wallet first signs a message (free) that becomes your hidden secret; then you send the stake. The other player calls heads or tails, and your reveal decides the coin
            together with their random value.
          </div>
          <button onClick={() => void a.create(stake, hours * 3600)} disabled={!ready} className="btn btn-gold h-12 w-full">
            {a.busy ?? (IS_LIVE ? "Open game" : "Opens at launch")}
          </button>
          {a.msg && (
            <p className="num text-[12.5px] text-soft">
              {a.msg.text}{" "}
              {a.msg.id != null && (
                <Link href={`/game/${a.msg.id}`} className="text-gold hover:underline">
                  open it →
                </Link>
              )}{" "}
              {a.msg.tx && (
                <a href={explorerTx(a.msg.tx)} target="_blank" rel="noreferrer" className="text-sea hover:underline">
                  tx ↗
                </a>
              )}
            </p>
          )}
        </div>
      </div>
    </Section>
  );
}
