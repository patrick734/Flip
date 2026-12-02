import { SITE } from "@/config/site";

/** The Flip mark: a coin split into heads (violet) and tails (lime). Drawn on a 64 grid. */
export const HEADS_PATH = "M30 8a24 24 0 0 0 0 48z";
export const TAILS_PATH = "M34 8a24 24 0 0 1 0 48z";

export function LogoMark({ size = 32, glow = false }: { size?: number; glow?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 64 64" aria-hidden="true" style={glow ? { filter: "drop-shadow(0 0 10px rgba(183,148,255,0.45))" } : undefined}>
      <path d={HEADS_PATH} fill="#B794FF" />
      <path d={TAILS_PATH} fill="#C6F432" />
    </svg>
  );
}

/** The brand name as a logo, in violet. */
export function Wordmark({ className = "" }: { className?: string }) {
  return <span className={`font-semibold tracking-tight text-gold ${className}`}>{SITE.brand.name}</span>;
}
