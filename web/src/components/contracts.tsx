"use client";

import { SITE } from "@/config/site";
import { explorerAddress } from "@/lib/chain";
import { Section } from "./ui";

/** What the contracts guarantee, and every address worth checking. */
export function Contracts() {
  const a = SITE.addresses;
  const rows: [string, string][] = [
    ["Flip game (stakes & payouts)", a.game],
    ["Fee vault", a.feeVault],
    ["Buyback & burn vault", a.burnVault],
    ["$" + SITE.brand.ticker + " token", a.token],
  ];
  const rules = [
    "Stakes sit in the game contract until the game settles or is cancelled. Nobody else can move them, including the team.",
    "The maker commits to a hidden secret before anyone joins; the taker adds a random seed when joining. The coin is computed from both, so neither player can aim it.",
    "If the maker doesn't reveal within the game's window, the taker can claim the whole pot. Holding back a losing reveal never helps.",
    "A cancel takes effect 2 minutes later and the game stays joinable until then, so nobody can dodge a join at the last second. Cancelled games cost nothing.",
    "The winner gets the pot minus a cut (2.5% at launch, never more than 5%) that goes to the fee vault, and from there to buying and burning $" + SITE.brand.ticker + ".",
    "The team can change the cut within its cap and the minimum stake, nothing else.",
  ];
  return (
    <Section id="contracts" index="05" title="Contracts & guarantees">
      <div className="grid gap-5 lg:grid-cols-2">
        <ul className="space-y-2 text-[13.5px] leading-relaxed text-soft">
          {rules.map((r) => (
            <li key={r} className="flex gap-2.5">
              <span className="num text-gold">›</span>
              {r}
            </li>
          ))}
        </ul>
        <div className="divide-y divide-line self-start border border-line">
          {rows.map(([label, addr]) => (
            <div key={label} className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1 px-3.5 py-2.5">
              <span className="text-[13px] text-soft">{label}</span>
              {addr ? (
                <a href={explorerAddress(addr)} target="_blank" rel="noreferrer" className="num break-all text-[11.5px] text-sea hover:underline">
                  {addr} ↗
                </a>
              ) : (
                <span className="num text-[11.5px] text-dim">at launch</span>
              )}
            </div>
          ))}
        </div>
      </div>
    </Section>
  );
}
