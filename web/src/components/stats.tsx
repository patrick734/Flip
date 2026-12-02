"use client";

import { useReadContract } from "wagmi";
import { ELYSIUM, IS_LIVE, SITE } from "@/config/site";
import { buybackAndBurnVaultAbi } from "@/lib/abis";
import { amount as fmt } from "@/lib/format";
import { useSettings } from "@/lib/flip";
import { Stat } from "./ui";

/** Running totals, read from the contracts. */
export function Stats() {
  const s = useSettings();
  const burn = SITE.addresses.burnVault;
  const burned = useReadContract({ address: burn as `0x${string}`, abi: buybackAndBurnVaultAbi, functionName: "totalTokensBurned", chainId: ELYSIUM.id, query: { enabled: !!burn } }).data as
    | bigint
    | undefined;
  if (!IS_LIVE) return null;
  return (
    <div className="grid grid-cols-2 gap-2.5 sm:grid-cols-4">
      <Stat label="Games settled" value={s.gamesSettled != null ? String(s.gamesSettled) : "…"} />
      <Stat label="HYPE in pots" accent="gold" value={s.totalWagered != null ? fmt(s.totalWagered) : "…"} />
      <Stat label="Cut to buy & burn" value={s.totalCut != null ? fmt(s.totalCut) : "…"} sub="HYPE" />
      <Stat label={`$${SITE.brand.ticker} burned`} accent="sea" value={burn ? (burned != null ? fmt(burned) : "…") : "after launch"} />
    </div>
  );
}
