"use client";

import { useEffect, useRef, useState } from "react";
import { useAccount, useReadContract } from "wagmi";
import { IS_LIVE } from "@/config/site";
import { explorerAddress } from "@/lib/chain";
import { amount as fmt, short } from "@/lib/format";
import { useNow } from "@/lib/hooks";
import { coinFor, game, payoutFor, SIDE, span, status, useGames, useSettings } from "@/lib/flip";
import { Coin } from "./coin";
import { GameRow } from "./game-row";
import { Stat } from "./ui";

/** One game: the coin, the players, what can be done now, and how to check the result yourself. */
export function GameView({ id }: { id: bigint }) {
  const now = useNow();
  const { address } = useAccount();
  const { cutBps } = useSettings();
  const count = useReadContract({ ...game, functionName: "gameCount", query: { enabled: IS_LIVE } }).data as bigint | undefined;
  const exists = count != null && id < count;
  const { games, refetch } = useGames(exists ? [id] : []);
  const g = games[0];
  const [spin, setSpin] = useState(false);
  const prev = useRef<number | null>(null);

  // Play the flip once when a game turns settled while the page is open.
  useEffect(() => {
    if (!g) return;
    if (prev.current != null && prev.current !== g.state && status(g, now) === "settled") setSpin(true);
    prev.current = g.state;
  }, [g, now]);

  if (!IS_LIVE) return <div className="panel p-5 text-[15px]">Games open once Flip is live.</div>;
  if (count != null && !exists) return <div className="panel p-5 text-[15px]">There&apos;s no game #{String(id)}.</div>;
  if (!g) return <div className="panel p-5 text-[15px] text-muted">Loading…</div>;

  const st = status(g, now);
  const secret = BigInt(g.secret) !== 0n ? g.secret : null;
  const me = address?.toLowerCase();
  const settled = st === "settled";
  const headline =
    settled && g.forfeited
      ? "The maker didn't reveal in time: the taker took the pot"
      : settled
        ? `${SIDE[g.coin]}! ${g.winner.toLowerCase() === me ? "You won" : `${short(g.winner)} won`}`
        : st === "joined"
          ? `${SIDE[g.side]} called. Waiting for the maker to reveal`
          : st === "forfeitable"
            ? "Reveal window passed: the taker wins"
            : st === "cancelled"
              ? "Cancelled"
              : "Open: call heads or tails";

  return (
    <div className="space-y-4">
      <div className="panel p-4 sm:p-5">
        <div className="flex flex-wrap items-center gap-5">
          <Coin side={settled && !g.forfeited ? g.coin : null} size={88} spin={spin} />
          <div className="min-w-0">
            <span className="label">Game #{String(g.id)}</span>
            <h1 className="mt-1 text-[22px] font-semibold tracking-tight sm:text-[28px]">{headline}</h1>
          </div>
        </div>
        <div className="mt-5 grid grid-cols-2 gap-2.5 sm:grid-cols-4">
          <Stat label="Stake each" value={fmt(g.stake)} sub="HYPE" />
          <Stat label="Winner gets" accent="gold" value={fmt(payoutFor(g.stake, cutBps))} sub="HYPE" />
          <Stat label="Taker's call" value={g.joinedAt ? SIDE[g.side] : "—"} />
          <Stat
            label={st === "joined" ? "Reveal within" : "Reveal window"}
            accent="sea"
            value={st === "joined" ? span(g.joinedAt + g.revealWindow - now) : span(g.revealWindow)}
          />
        </div>
        <p className="num mt-3 text-[11.5px] leading-relaxed text-muted">
          Maker{" "}
          <a href={explorerAddress(g.maker)} target="_blank" rel="noreferrer" className="hover:text-sea">
            {short(g.maker)}
          </a>
          {me === g.maker.toLowerCase() && <span className="text-gold"> (you)</span>}
          {g.joinedAt > 0 && (
            <>
              {" "}
              · taker{" "}
              <a href={explorerAddress(g.taker)} target="_blank" rel="noreferrer" className="hover:text-sea">
                {short(g.taker)}
              </a>
              {me === g.taker.toLowerCase() && <span className="text-gold"> (you)</span>}
            </>
          )}
        </p>
      </div>

      <div className="panel">
        <GameRow g={g} now={now} cutBps={cutBps} onDone={refetch} />
      </div>

      <div className="panel p-4 text-[13px] leading-relaxed text-soft sm:p-5">
        <span className="label">Check it yourself</span>
        <p className="mt-2">
          Before anyone joined, the maker locked in a hidden secret (its hash is the commitment). The taker then added a random seed. The coin is the lowest bit of keccak256(secret,
          seed): 0 is heads, 1 is tails. The contract checks the secret against the commitment before it pays anyone.
        </p>
        <dl className="num mt-3 space-y-1.5 break-all text-[11.5px] text-muted">
          <div>
            <dt className="inline text-dim">commitment </dt>
            <dd className="inline">{g.commit}</dd>
          </div>
          {g.joinedAt > 0 && (
            <div>
              <dt className="inline text-dim">taker&apos;s seed </dt>
              <dd className="inline">{g.seed}</dd>
            </div>
          )}
          {secret && (
            <>
              <div>
                <dt className="inline text-dim">maker&apos;s secret </dt>
                <dd className="inline">{secret}</dd>
              </div>
              <div>
                <dt className="inline text-dim">recomputed coin </dt>
                <dd className="inline text-gold">{SIDE[coinFor(secret, g.seed)]}</dd>
              </div>
            </>
          )}
        </dl>
      </div>
    </div>
  );
}
