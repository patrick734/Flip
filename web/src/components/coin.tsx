import { HEADS_PATH, TAILS_PATH } from "./logo";

/** A coin showing heads (violet, H) or tails (lime, T); `spin` animates it once. */
export function Coin({ side, size = 28, spin = false }: { side: number | null; size?: number; spin?: boolean }) {
  const heads = side === 0;
  const unknown = side == null;
  return (
    <svg width={size} height={size} viewBox="0 0 64 64" aria-label={unknown ? "coin" : heads ? "heads" : "tails"} className={spin ? "coin-spin" : undefined}>
      {unknown ? (
        <>
          <path d={HEADS_PATH} fill="#B794FF" opacity={0.55} />
          <path d={TAILS_PATH} fill="#C6F432" opacity={0.55} />
        </>
      ) : (
        <>
          <circle cx="32" cy="32" r="26" fill={heads ? "#B794FF" : "#C6F432"} />
          <circle cx="32" cy="32" r="20" fill="none" stroke="#050607" strokeOpacity={0.35} strokeWidth="2" />
          <text x="32" y="41" textAnchor="middle" fontSize="26" fontWeight="700" fontFamily="ui-monospace, monospace" fill="#0b0716">
            {heads ? "H" : "T"}
          </text>
        </>
      )}
    </svg>
  );
}
