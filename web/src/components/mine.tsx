"use client";

import { useAccount, useReadContract } from "wagmi";
import { IS_LIVE } from "@/config/site";
import { useFlip } from "@/lib/actions";
import { amount as fmt } from "@/lib/format";
import { useNow } from "@/lib/hooks";
import { game, status, useGames, useSettings } from "@/lib/flip";
import { GameRow } from "./game-row";
import { Section } from "./ui";

/** Games you opened or joined, with anything waiting on you first. */
export function Mine() {
  const { address } = useAccount();
  const now = useNow();
  const { cutBps } = useSettings();
  const q = { enabled: IS_LIVE && !!address, refetchInterval: 8_000 };
  const made = useReadContract({ ...game, functionName: "gamesMadeBy", args: [address!], query: q }).data as bigint[] | undefined;
  const joined = useReadContract({ ...game, functionName: "gamesJoinedBy", args: [address!], query: q }).data as bigint[] | undefined;
  const owed = useReadContract({ ...game, functionName: "owed", args: [address!], query: q }).data as bigint | undefined;
  const ids = [...new Set([...(made ?? []), ...(joined ?? [])].map(String))].map(BigInt).sort((x, y) => (x > y ? -1 : 1));
  const { games, refetch, isLoading } = useGames(ids);
  const a = useFlip(refetch);
  const me = address?.toLowerCase();
  const urgent = (s: ReturnType<typeof status>, isMaker: boolean) => (s === "joined" && isMaker) || s === "forfeitable" || s === "closed";
  const sorted = [...games].sort((x, y) => Number(urgent(status(y, now), y.maker.toLowerCase() === me)) - Number(urgent(status(x, now), x.maker.toLowerCase() === me)));
  const toReveal = games.filter((g) => status(g, now) === "joined" && g.maker.toLowerCase() === me).length;

  return (
    <Section id="mine" index="04" title="My games" right={toReveal ? <span className="chip border-gold/60 text-gold">{toReveal} to reveal</span> : undefined}>
      {owed != null && owed > 0n && (
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2 border border-gold/40 px-3.5 py-2.5 text-[13px]">
          <span>
            {fmt(owed)} HYPE couldn&apos;t be sent to your wallet automatically and is waiting for you.
          </span>
          <button onClick={() => void a.withdrawOwed()} disabled={!!a.busy} className="btn btn-gold h-8">
            {a.busy ?? "Withdraw"}
          </button>
        </div>
      )}
      {!IS_LIVE ? (
        <p className="text-sm text-muted">Your games show here once Flip is live.</p>
      ) : !address ? (
        <p className="text-sm text-muted">Connect your wallet to see games you opened or joined.</p>
      ) : isLoading ? (
        <p className="text-sm text-muted">Loading…</p>
      ) : !games.length ? (
        <p className="text-sm text-muted">You haven&apos;t played yet.</p>
      ) : (
        <div className="divide-y divide-line border border-line">
          {sorted.map((g) => (
            <GameRow key={String(g.id)} g={g} now={now} cutBps={cutBps} onDone={refetch} />
          ))}
        </div>
      )}
    </Section>
  );
}
