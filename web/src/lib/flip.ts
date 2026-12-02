"use client";

import { encodeAbiParameters, keccak256, toHex, type Address, type Hex } from "viem";
import { useReadContracts } from "wagmi";
import { ELYSIUM, IS_LIVE, SITE } from "@/config/site";
import { flipGameAbi } from "./abis";

export const ZERO = "0x0000000000000000000000000000000000000000" as Address;
export const game = { address: SITE.addresses.game as Address, abi: flipGameAbi, chainId: ELYSIUM.id } as const;

/** Matches the contract's State enum. */
export const STATE = { None: 0, Open: 1, Joined: 2, Settled: 3, Cancelled: 4 } as const;
export const SIDE = ["Heads", "Tails"] as const;

export type Game = {
  id: bigint;
  maker: Address;
  state: number;
  side: number;
  coin: number;
  forfeited: boolean;
  revealWindow: number;
  makerIndex: number;
  createdAt: number;
  taker: Address;
  joinedAt: number;
  closesAt: number;
  winner: Address;
  stake: bigint;
  commit: Hex;
  seed: Hex;
  secret: Hex;
};

/** Reads games by id. */
export function useGames(ids: readonly bigint[]) {
  const q = useReadContracts({
    allowFailure: false,
    contracts: ids.map((id) => ({ ...game, functionName: "getGame" as const, args: [id] as const })),
    query: { enabled: IS_LIVE && ids.length > 0, refetchInterval: 8_000 },
  });
  const games: Game[] = (q.data ?? []).map((r, i) => {
    const g = r as Record<string, unknown>;
    return {
      ...(g as unknown as Game),
      id: ids[i],
      state: Number(g.state),
      side: Number(g.side),
      coin: Number(g.coin),
      revealWindow: Number(g.revealWindow),
      makerIndex: Number(g.makerIndex),
      createdAt: Number(g.createdAt),
      joinedAt: Number(g.joinedAt),
      closesAt: Number(g.closesAt),
    };
  });
  return { games, refetch: q.refetch, isLoading: q.isLoading && ids.length > 0 };
}

export const lastIds = (count: bigint | undefined, n: number) => {
  const c = Number(count ?? 0n);
  return Array.from({ length: Math.min(c, n) }, (_, i) => BigInt(c - 1 - i));
};

export type Status = "open" | "closing" | "closed" | "joined" | "forfeitable" | "settled" | "cancelled";

export function status(g: Game, now: number): Status {
  if (g.state === STATE.Settled) return "settled";
  if (g.state === STATE.Cancelled) return "cancelled";
  if (g.state === STATE.Joined) return now >= g.joinedAt + g.revealWindow ? "forfeitable" : "joined";
  if (g.closesAt) return now >= g.closesAt ? "closed" : "closing";
  return "open";
}

export const joinable = (g: Game, now: number) => {
  const s = status(g, now);
  return s === "open" || s === "closing";
};

/** What the winner receives: the pot minus the cut. */
export const payoutFor = (stake: bigint, cutBps: number) => 2n * stake - (2n * stake * BigInt(cutBps)) / 10_000n;

// ------------------------------------------------------------------ secrets

/**
 * The message the maker signs. Wallets sign deterministically, so signing the same message again later gives the
 * same signature, and so the same secret: nothing has to be stored to reveal.
 */
export const secretMessage = (maker: Address, index: number) =>
  `Flip: secret for my game no. ${index}\nWallet ${maker.toLowerCase()}\nContract ${game.address.toLowerCase()}\n\nSigning this only creates your game's hidden coin secret. It doesn't move any funds.`;

export const secretFromSignature = (sig: Hex) => keccak256(sig);

/** Same as the contract's commitOf(maker, secret). */
export const commitOf = (maker: Address, secret: Hex) =>
  keccak256(encodeAbiParameters([{ type: "address" }, { type: "address" }, { type: "bytes32" }], [game.address, maker, secret]));

/** Same as the contract's coinFor(secret, seed): 0 = heads, 1 = tails. */
export const coinFor = (secret: Hex, seed: Hex) => Number(BigInt(keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "bytes32" }], [secret, seed]))) & 1n);

export const randomSeed = (): Hex => toHex(crypto.getRandomValues(new Uint8Array(32)));

/** A backup copy of a secret in this browser, keyed by its commitment (the signature can always re-derive it). */
const KEY = (commit: string) => `flip-secret:${game.address.toLowerCase()}:${commit.toLowerCase()}`;
export function keepSecret(commit: Hex, secret: Hex) {
  try {
    localStorage.setItem(KEY(commit), secret);
  } catch {}
}
export function savedSecret(commit: Hex): Hex | null {
  try {
    return (localStorage.getItem(KEY(commit)) as Hex | null) ?? null;
  } catch {
    return null;
  }
}

/** "3h 12m", "45m", "20s" */
export function span(seconds: number): string {
  const s = Math.max(0, Math.floor(seconds));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (h >= 24) return `${Math.floor(h / 24)}d ${h % 24}h`;
  if (h >= 1) return m ? `${h}h ${m}m` : `${h}h`;
  if (m >= 1) return `${m}m`;
  return `${s}s`;
}

/** The cut (basis points), minimum stake and running totals. */
export function useSettings() {
  const q = useReadContracts({
    allowFailure: false,
    contracts: (["cutBps", "minStake", "totalWagered", "totalCut", "gamesSettled", "gameCount"] as const).map((functionName) => ({ ...game, functionName })),
    query: { enabled: IS_LIVE, refetchInterval: 10_000 },
  });
  const d = q.data as [number, bigint, bigint, bigint, bigint, bigint] | undefined;
  return { cutBps: d ? Number(d[0]) : 250, minStake: d?.[1], totalWagered: d?.[2], totalCut: d?.[3], gamesSettled: d?.[4], gameCount: d?.[5], refetch: q.refetch };
}
