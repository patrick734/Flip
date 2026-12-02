# Flip ($FLIP)

Head-to-head HYPE coin flips on **Elysium mainnet** (chain 99901). One player opens a game with a stake, another
matches it and calls heads or tails, and the winner takes the pot minus a small cut. The coin comes from both players'
random values (commit-reveal), so neither can steer it. The cut goes to buying and burning $FLIP.

| Folder | What's in it |
|---|---|
| `contracts/` | Foundry: `FlipGame`, `FlipFeeVault`, `BuybackAndBurnVault`, tests (incl. fuzz tests), deploy, burn-vault and verify scripts |
| `web/` | Next.js site: open a game, open games, latest flips, my games, a page per game with a "check it yourself" panel, docs |
| `brand/` | Token image, X profile picture and banner |
| `tools/` | `launch-check.py`: which snipers are active before a launch, and a report on a launch afterwards |

## How a game works

1. **Open.** The maker sends the stake with `create(commit, revealWindow)`, where
   `commit = keccak256(abi.encode(game, maker, secret))`. On the site the secret is `keccak256` of the maker's
   signature of a fixed message naming the game number and the contract. Wallets sign deterministically, so the maker
   can re-create it from any browser; the site also keeps a copy locally.
2. **Join.** A taker matches the stake and calls `join(id, side, seed)` with a random 32-byte seed.
3. **Reveal.** `reveal(id, secret)` checks the secret against the commitment. The coin is the lowest bit of
   `keccak256(abi.encode(secret, seed))` (0 = heads), and the taker wins if it matches their call. The winner is paid in
   the same transaction; the secret is stored on the game so anyone can recompute the coin.

Why it's fair:
- The maker fixed the secret before seeing the seed, and the taker picked the seed without knowing the secret.
- A maker who doesn't reveal within the window forfeits: `claimForfeit` gives the taker the pot. So withholding a
  losing reveal never helps.
- `cancel` takes effect 2 minutes later, and the game stays joinable until then, so a maker can't dodge a join.
- Each commitment can be used once. If a payout can't be delivered, it's held for that wallet to withdraw, so nobody
  can block a settle.

**The cut.** Each settled game sends `cutBps` of the pot (2.5% by default, capped at 5%) to `FlipFeeVault`. After
$FLIP launches, `DeployBurn.s.sol` deploys a `BuybackAndBurnVault` for the $FLIP/HYPE pool and makes it the fee
vault's treasury. From then on, anyone can call `withdraw()` on the fee vault and then `triggerBurn` on the burn vault
to buy $FLIP and send it to the burn address. The burn vault is the one tested and used in Stockdrip; it limits price
impact per swap and never lets the owner take the HYPE or the token. Montra's pool hook rejects a swap that stops partway at a price
limit, so the burn vault is deployed with small batches (at most 1 HYPE) and the widest price limit (15%), so each burn
completes in full. `test/BurnFork.t.sol` checks this against the live $FLIP pool.

The owner can change the cut within its cap and the minimum stake. Nothing else.

## Tests

```bash
cd contracts && npm install && forge test        # 39 tests: 11 for the game (incl. a fuzz test), 28 for the burn vault
cd ../web && npm install && npm run typecheck && npm run build
```

The site was also tested end to end on a local chain:
- open, join and reveal;
- reveal from a fresh browser with no saved secret (re-derived from the signature);
- a cancel that stays joinable during its delay, then returns the stake;
- a maker who never reveals, with the taker claiming the pot.

## Launch runbook

1. **Deploy** from a fresh wallet: `forge script script/Deploy.s.sol --rpc-url https://rpc.elysium.kinetiq.xyz --broadcast --account <keystore>`.
   Optional env: `OWNER`, `TREASURY`, `CUT_BPS`, `MIN_STAKE` (wei).
2. **Verify**: `OWNER=0x… ./script/verify.sh <vault> <game>`.
3. **Fill in `web/src/config/site.ts`** (`game`, `feeVault`) and put the site on Vercel (root `web`).
4. **Before launching $FLIP**: `python3 tools/launch-check.py bots`. **After**: `python3 tools/launch-check.py report <token> --x <your X> --site <your site>`.
5. **After $FLIP launches**: run `DeployBurn.s.sol` with the pool's settings (`TOKEN`, `POOL_FEE`, `TICK_SPACING`,
   `HOOKS`, `FEE_VAULT`), then set `addresses.token` and `addresses.burnVault`.
