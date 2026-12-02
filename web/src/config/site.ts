/**
 * Every setting for the Flip site lives here. Until the game's address is set, the site shows its pre-launch state.
 */

export const SITE = {
  brand: {
    name: "Flip",
    ticker: "FLIP",
    tagline: "Head-to-head HYPE coin flips on Elysium. Commit-reveal so nobody can rig the coin; a cut of every pot buys and burns $FLIP.",
  },

  /** On-chain addresses on Elysium mainnet (chain 99901). Empty = not deployed yet. */
  addresses: {
    game: "0x8f408342d52fC77fb180D33Eef008dF06F106D31" as `0x${string}` | "",
    feeVault: "0x419489b21Fe4F72Cf3C20c7E2A4D9bb2c6a9fede" as `0x${string}` | "",
    /** The $FLIP buyback-and-burn vault, deployed after $FLIP launches. */
    burnVault: "" as `0x${string}` | "",
    /** The $FLIP token, once launched on Montra. */
    token: "0x8229c519f1ad02c784c9fbacdaf86993aa342539" as `0x${string}` | "",
  },

  /** Quick picks for a stake, in HYPE. */
  stakes: ["0.1", "0.5", "1", "5"],
  /** Quick picks for how long the maker has to reveal once someone joins, in hours. */
  revealHours: [1, 6, 24],
  /** How many of the latest games the lobby and the results read. */
  scanSize: 80,

  links: {
    /** The site's own address: share cards and links on X point here. NEXT_PUBLIC_SITE_URL overrides it. */
    site: process.env.NEXT_PUBLIC_SITE_URL || "https://flip.example",
    montraTrade: "https://montramarkets.xyz",
    x: "",
    telegram: "",
  },
} as const;

/** Elysium mainnet (Kinetiq's Hyperliquid L2). */
export const ELYSIUM = {
  id: 99901,
  name: "Elysium",
  rpc: process.env.NEXT_PUBLIC_ELYSIUM_RPC_URL || "https://rpc.elysium.kinetiq.xyz",
  explorer: "https://elysium.kinetiq.xyz/explorer",
  multicall3: "0xcA11bde05977b3631167028862bE2a173976CA11" as `0x${string}`,
} as const;

/** Live once the game is set. */
export const IS_LIVE = Boolean(SITE.addresses.game);
