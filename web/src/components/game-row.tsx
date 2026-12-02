"use client";

import Link from "next/link";
import { useAccount } from "wagmi";
import { explorerTx } from "@/lib/chain";
import { useFlip } from "@/lib/actions";
import { amount as fmt, short } from "@/lib/format";
import { payoutFor, SIDE, span, status, type Game } from "@/lib/flip";
import { Coin } from "./coin";

/** One game as a line, with the action that fits whoever is looking at it. */
export function GameRow({ g, now, cutBps, onDone }: { g: Game; now: number; cutBps: number; onDone?: () => unknown }) {
  const { address } = useAccount();
  const a = useFlip(onDone);
  const me = address?.toLowerCase();
  const isMaker = me === g.maker.toLowerCase();
  const isTaker = me === g.taker.toLowerCase();
  const st = status(g, now);
  const win = payoutFor(g.stake, cutBps);
  const deadline = g.joinedAt + g.revealWindow;
  const btn = "btn h-8 px-3 text-[11px]";

  let action: React.ReactNode = null;
  if ((st === "open" || st === "closing") && !isMaker)
    action = (
      <span className="flex gap-1.5">
        <button onClick={() => void a.join(g, 0)} disabled={!!a.busy} className={`${btn} btn-gold`}>
          Heads
        </button>
        <button onClick={() => void a.join(g, 1)} disabled={!!a.busy} className={`${btn} btn-sea`}>
          Tails
        </button>
      </span>
    );
  else if (st === "open" && isMaker)
    action = (
      <button onClick={() => void a.cancel(g)} disabled={!!a.busy} className={btn}>
        Cancel
      </button>
    );
  else if (st === "closed")
    action = (
      <button onClick={() => void a.reclaim(g)} disabled={!!a.busy} className={btn}>
        {isMaker ? "Take stake back" : "Return stake"}
      </button>
    );
  else if (st === "joined" && isMaker)
    action = (
      <button onClick={() => void a.reveal(g)} disabled={!!a.busy} className={`${btn} btn-gold`}>
        Reveal · {span(deadline - now)}
      </button>
    );
  else if (st === "forfeitable")
    action = (
      <button onClick={() => void a.claimForfeit(g)} disabled={!!a.busy} className={`${btn} btn-sea`}>
        {isTaker ? "Claim the pot" : "Settle (forfeit)"}
      </button>
    );

  const result =
    st === "settled" ? (
      g.forfeited ? (
        <span className="text-sea">maker didn&apos;t reveal · {short(g.winner)} took {fmt(win)}</span>
      ) : (
        <span>
          {SIDE[g.coin]} · <span className={g.winner.toLowerCase() === me ? "text-gold" : "text-soft"}>{g.winner.toLowerCase() === me ? "you won" : `${short(g.winner)} won`}</span> {fmt(win)}
        </span>
      )
    ) : st === "joined" ? (
      <span>
        {short(g.taker)}
        {isTaker && " (you)"} called {SIDE[g.side].toLowerCase()} · reveal within {span(deadline - now)}
      </span>
    ) : st === "forfeitable" ? (
      <span className="text-sea">reveal window passed: the taker wins</span>
    ) : st === "cancelled" ? (
      <span className="text-dim">cancelled</span>
    ) : st === "closing" ? (
      <span className="text-amber">closing in {span(g.closesAt - now)}</span>
    ) : st === "closed" ? (
      <span className="text-dim">closed, stake waiting to go back</span>
    ) : (
      <span className="text-gold">open · winner gets {fmt(win)} HYPE</span>
    );

  return (
    <div className="num px-3.5 py-3 text-[12.5px]">
      <div className="grid items-center gap-x-4 gap-y-2 sm:grid-cols-[auto_1fr_1.6fr_auto]">
        <Link href={`/game/${g.id}`} className="flex items-center gap-2.5 hover:opacity-80">
          <Coin side={st === "settled" && !g.forfeited ? g.coin : null} size={26} />
          <span>
            <b className="text-[14px] text-text">{fmt(g.stake)}</b> <span className="text-muted">HYPE</span>
            <span className="ml-2 text-dim">#{String(g.id)}</span>
          </span>
        </Link>
        <span className="text-muted">
          by {isMaker ? <span className="text-gold">you</span> : short(g.maker)}
        </span>
        <span className="text-muted">{result}</span>
        <span className="sm:justify-self-end">{action}</span>
      </div>
      {a.msg && (
        <p className="mt-2 text-[12px] text-soft">
          {a.msg.text}{" "}
          {a.msg.tx && (
            <a href={explorerTx(a.msg.tx)} target="_blank" rel="noreferrer" className="text-sea hover:underline">
              tx ↗
            </a>
          )}
        </p>
      )}
      {a.busy && <p className="mt-2 text-[12px] text-muted">{a.busy}</p>}
    </div>
  );
}
