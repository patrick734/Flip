"use client";

import { useReadContract } from "wagmi";
import { IS_LIVE, SITE } from "@/config/site";
import { useNow } from "@/lib/hooks";
import { game, joinable, lastIds, STATE, useGames, useSettings } from "@/lib/flip";
import { GameRow } from "./game-row";
import { Section } from "./ui";

/** Open games to join, and the latest results, from the most recent games. */
export function Lobby() {
  const now = useNow();
  const { cutBps } = useSettings();
  const count = useReadContract({ ...game, functionName: "gameCount", query: { enabled: IS_LIVE, refetchInterval: 8_000 } }).data as bigint | undefined;
  const { games, refetch, isLoading } = useGames(lastIds(count, SITE.scanSize));
  const open = games.filter((g) => joinable(g, now));
  // Open and in-progress games share one list, so a row stays put (with its message) when someone joins it.
  const active = games.filter((g) => joinable(g, now) || g.state === STATE.Joined);
  const done = games.filter((g) => g.state === STATE.Settled).slice(0, 15);
  const empty = (t: string) => <p className="text-sm text-muted">{t}</p>;
  const list = (items: typeof games) => (
    <div className="divide-y divide-line border border-line">
      {items.map((g) => (
        <GameRow key={String(g.id)} g={g} now={now} cutBps={cutBps} onDone={refetch} />
      ))}
    </div>
  );
  return (
    <>
      <Section id="lobby" index="02" title="Open games" right={<span className="num text-[11.5px] text-muted">{open.length} open · {active.length - open.length} waiting for a reveal</span>}>
        {!IS_LIVE ? empty("Games show here once Flip is live.") : isLoading || count == null ? empty("Loading…") : active.length ? list(active) : empty("No open games right now. Open one above.")}
      </Section>
      <Section id="results" index="03" title="Latest flips">
        {!IS_LIVE ? empty("Results show here once Flip is live.") : done.length ? list(done) : empty("No games settled yet.")}
      </Section>
    </>
  );
}
