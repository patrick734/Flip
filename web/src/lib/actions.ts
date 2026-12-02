"use client";

import { useQueryClient } from "@tanstack/react-query";
import { useState } from "react";
import { parseEventLogs, type Hex } from "viem";
import { usePublicClient, useSignMessage, useWriteContract } from "wagmi";
import { ELYSIUM } from "@/config/site";
import { flipGameAbi } from "./abis";
import { commitOf, game, keepSecret, randomSeed, savedSecret, secretFromSignature, secretMessage, type Game } from "./flip";
import { explain, useReadyWallet } from "./hooks";

export type Msg = { text: string; tx?: string; id?: bigint } | null;

/** Every write the site makes, with a busy label and a result message. */
export function useFlip(onDone?: () => unknown) {
  const qc = useQueryClient();
  const pc = usePublicClient({ chainId: ELYSIUM.id });
  const { address, ensure } = useReadyWallet();
  const { writeContractAsync } = useWriteContract();
  const { signMessageAsync } = useSignMessage();
  const [busy, setBusy] = useState<string | null>(null);
  const [msg, setMsg] = useState<Msg>(null);

  const run = async (label: string, send: () => Promise<Hex>, done: (logs: { id?: bigint }) => string) => {
    setMsg(null);
    try {
      setBusy("Preparing…");
      await ensure();
      const hash = await send();
      setBusy(`${label}…`);
      const r = await pc!.waitForTransactionReceipt({ hash });
      const created = parseEventLogs({ abi: flipGameAbi, logs: r.logs, eventName: "GameCreated" })[0];
      const id = created?.args.id;
      setMsg({ text: done({ id }), tx: hash, id });
      await Promise.all([qc.invalidateQueries(), onDone?.()]);
      return true;
    } catch (e) {
      setMsg({ text: explain(e) });
      return false;
    } finally {
      setBusy(null);
    }
  };

  /** The maker's secret for a game: from this browser if kept, otherwise by signing the same message again. */
  const secretFor = async (g: Game): Promise<Hex> => {
    const kept = savedSecret(g.commit);
    if (kept && commitOf(g.maker, kept) === g.commit) return kept;
    setBusy("Sign to unlock your secret…");
    const secret = secretFromSignature(await signMessageAsync({ message: secretMessage(g.maker, g.makerIndex) }));
    if (commitOf(g.maker, secret) !== g.commit) {
      throw new Error("That signature doesn't match this game's secret. Use the wallet that opened the game, in the browser you opened it from.");
    }
    keepSecret(g.commit, secret);
    return secret;
  };

  return {
    busy,
    msg,
    setMsg,
    create: (stake: bigint, revealWindow: number) =>
      run(
        "Opening",
        async () => {
          const maker = address!;
          const index = Number(await pc!.readContract({ ...game, functionName: "gamesMadeCount", args: [maker] }));
          setBusy("Sign to create your secret (free)…");
          const secret = secretFromSignature(await signMessageAsync({ message: secretMessage(maker, index) }));
          const commit = commitOf(maker, secret);
          keepSecret(commit, secret);
          setBusy("Open the game: confirm in wallet…");
          return writeContractAsync({ ...game, functionName: "create", args: [commit, revealWindow], value: stake });
        },
        ({ id }) => `Game #${id ?? "?"} is open. Keep an eye on it: once someone joins you have to reveal in time.`,
      ),
    join: (g: Game, side: 0 | 1) =>
      run(
        "Joining",
        () => (setBusy("Confirm in wallet…"), writeContractAsync({ ...game, functionName: "join", args: [g.id, side, randomSeed()], value: g.stake })),
        () => `You're in game #${g.id} on ${side ? "tails" : "heads"}. The maker now reveals the coin.`,
      ),
    reveal: (g: Game) =>
      run(
        "Flipping",
        async () => {
          const secret = await secretFor(g);
          setBusy("Reveal: confirm in wallet…");
          return writeContractAsync({ ...game, functionName: "reveal", args: [g.id, secret] });
        },
        () => `Game #${g.id} is settled.`,
      ),
    cancel: (g: Game) =>
      run(
        "Cancelling",
        () => (setBusy("Confirm in wallet…"), writeContractAsync({ ...game, functionName: "cancel", args: [g.id] })),
        () => `Game #${g.id} closes in 2 minutes (it can still be joined until then). Then take your stake back.`,
      ),
    reclaim: (g: Game) =>
      run(
        "Returning",
        () => (setBusy("Confirm in wallet…"), writeContractAsync({ ...game, functionName: "reclaim", args: [g.id] })),
        () => `Game #${g.id} closed; your stake is back.`,
      ),
    claimForfeit: (g: Game) =>
      run(
        "Claiming",
        () => (setBusy("Confirm in wallet…"), writeContractAsync({ ...game, functionName: "claimForfeit", args: [g.id] })),
        () => `The maker didn't reveal in time: the pot of game #${g.id} went to the taker.`,
      ),
    withdrawOwed: () =>
      run(
        "Withdrawing",
        () => (setBusy("Confirm in wallet…"), writeContractAsync({ ...game, functionName: "withdrawOwed" })),
        () => "Sent to your wallet.",
      ),
  };
}
