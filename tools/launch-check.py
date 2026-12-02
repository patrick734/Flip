#!/usr/bin/env python3
"""
Launch checklist for Montra launches on Elysium. Read-only: it only reads public chain data, never a key.

  python3 tools/launch-check.py bots [--hours 2]
      Which sniper wallets are buying new Montra launches right now, how big a share they take, and the smallest
      first buy each one bought. Run it shortly before launching.

  python3 tools/launch-check.py report <token> [--x https://x.com/you] [--site https://yoursite]
      After launching: what went into the launch transaction (name, links, first buy), which wallets bought in the
      first 5 blocks and how much, and anything that looks wrong (pre-filled ?s= links, a website or X account that
      isn't the one you meant, a first buy outside the usual range).

Standard library only. The defaults (RPC, contracts, thresholds) are at the top.
"""
import argparse
import json
import re
import sys
import time
import urllib.error
import urllib.request
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

RPC = "https://rpc.elysium.kinetiq.xyz"
POOL_MANAGER = "0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1"
MONTRA_HOOK = "6b1216a40b65c83e9c9e18a562c446697b8cf8ec"
INITIALIZE = "0xdd466e674ea557f56295e2d0218a125ea4b4f0f6f3307b95f85e6110838d6438"
TRANSFER = "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
SECONDS_PER_BLOCK = 0.105
FIRST_BLOCKS = 5
MIN_FIRST_BUY = 0.1  # launches with a smaller first buy are skipped in `bots`
REGULAR = 4  # a wallet counts as a regular sniper after this many launches in the window
FIRST_BUY_MIN = 0.17  # the smallest first buy any regular sniper has bought (0xb684, 0x99e3); run `bots` for today's
PM_TOPIC = "0x" + "0" * 24 + POOL_MANAGER[2:].lower()


def rpc(method, params, tries=6):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    req = urllib.request.Request(RPC, body, {"content-type": "application/json", "user-agent": "curl/8.5.0"})
    for attempt in range(tries):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                out = json.load(r)
            break
        except urllib.error.HTTPError as e:
            # The public RPC rate-limits bursts (429) and sometimes hiccups (5xx): wait a little and try again.
            if e.code not in (429, 500, 502, 503, 504) or attempt == tries - 1:
                raise
            time.sleep(1.5 * (attempt + 1))
    if "error" in out:
        raise RuntimeError(out["error"])
    return out["result"]


def launches(from_block, to_block):
    logs, b = [], from_block
    while b <= to_block:
        e = min(to_block, b + 49_999)
        logs += rpc("eth_getLogs", [{"address": POOL_MANAGER, "topics": [INITIALIZE], "fromBlock": hex(b), "toBlock": hex(e)}])
        b = e + 1
    return [l for l in logs if MONTRA_HOOK in l["data"].lower()]


def first_buyers(token, block, creator):
    """Wallets (other than the creator) that bought in the launch block and the next few, as % of supply."""
    tr = rpc("eth_getLogs", [{"address": token, "topics": [TRANSFER, PM_TOPIC], "fromBlock": hex(block), "toBlock": hex(block + FIRST_BLOCKS)}])
    supply = int(rpc("eth_call", [{"to": token, "data": "0x18160ddd"}, "latest"]), 16) or 1
    got = defaultdict(int)
    for t in tr:
        w = "0x" + t["topics"][2][26:]
        if w != creator:
            got[w] += int(t["data"], 16)
    return {w: a / supply * 100 for w, a in got.items()}


def texts(calldata):
    return [t.decode("latin1") for t in re.findall(rb"[ -~]{3,}", bytes.fromhex(calldata[2:]))]


def utc(ts):
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%d %b %H:%M UTC")


# --------------------------------------------------------------------------- bots


def cmd_bots(hours):
    head = int(rpc("eth_blockNumber", []), 16)
    logs = launches(head - int(hours * 3600 / SECONDS_PER_BLOCK), head)
    print(f"{len(logs)} Montra launches in the last {hours:g}h; reading those with a first buy of {MIN_FIRST_BUY}+ HYPE…", flush=True)

    def one(l):
        try:
            tx = rpc("eth_getTransactionByHash", [l["transactionHash"]])
            buy = int(tx["value"], 16) / 1e18
            if buy < MIN_FIRST_BUY:
                return None
            j = " ".join(texts(tx["input"]))
            token = "0x" + l["topics"][3][26:]
            return {"buy": buy, "montra_page": "ipfs://" in j, "bots": first_buyers(token, int(l["blockNumber"], 16), tx["from"].lower())}
        except Exception:
            return None

    with ThreadPoolExecutor(12) as ex:
        rows = [r for r in ex.map(one, logs) if r]
    seen = Counter(w for r in rows for w in r["bots"])
    regular = {w for w, n in seen.items() if n >= REGULAR}
    if not rows:
        print("No launches to read.")
        return
    print(f"\n{len(rows)} launches read. {sum(1 for r in rows if set(r['bots']) & regular)} got at least one regular sniper.\n")
    print("wallet        launches  typical share  biggest  smallest first buy it bought")
    stats = []
    for w in regular:
        shares = sorted(r["bots"][w] for r in rows if w in r["bots"])
        buys = [r["buy"] for r in rows if w in r["bots"]]
        stats.append((sum(shares), w, len(shares), shares[len(shares) // 2], shares[-1], min(buys)))
    for _, w, n, med, mx, mn in sorted(stats, reverse=True)[:15]:
        print(f"{w[:10]}…  {n:8d}  {med:12.1f}%  {mx:6.1f}%  {mn:8.2f} HYPE")
    for label, pick in [("Montra's own page", True), ("other launch tools", False)]:
        g = [r for r in rows if r["montra_page"] == pick]
        if g:
            hit = sum(1 for r in g if set(r["bots"]) & regular) / len(g) * 100
            print(f"\nLaunched from {label}: {len(g)} launches, {hit:.0f}% sniped by a regular", end="")
    print("\n")
    for lo, hi in [(0.1, 0.4), (0.4, 0.6), (0.6, 1.0), (1.0, 3.0)]:
        g = [r for r in rows if lo <= r["buy"] < hi and r["montra_page"]]
        if g:
            hit = sum(1 for r in g if set(r["bots"]) & regular) / len(g) * 100
            print(f"First buy {lo}-{hi} HYPE: {len(g):4d} launches, {hit:3.0f}% sniped by a regular")


# ------------------------------------------------------------------------- report


def cmd_report(token, want_x, want_site):
    token = token.lower()
    head = int(rpc("eth_blockNumber", []), 16)
    topics = [INITIALIZE, None, "0x" + "0" * 64, "0x" + "0" * 24 + token[2:]]
    found = []
    b = head - 2_000_000
    while b <= head and not found:
        e = min(head, b + 49_999)
        found = rpc("eth_getLogs", [{"address": POOL_MANAGER, "topics": topics, "fromBlock": hex(b), "toBlock": hex(e)}])
        b = e + 1
    if not found:
        sys.exit("No Montra pool found for that token in the last ~2.5 days.")
    l = found[0]
    block = int(l["blockNumber"], 16)
    tx = rpc("eth_getTransactionByHash", [l["transactionHash"]])
    ts = int(rpc("eth_getBlockByNumber", [hex(block), False])["timestamp"], 16)
    creator = tx["from"].lower()
    buy = int(tx["value"], 16) / 1e18
    t = texts(tx["input"])
    links = [s for s in t if re.search(r"https?://", s)]
    print(f"Launched {utc(ts)} by {creator} (its transaction no. {int(tx['nonce'], 16)}), first buy {buy:g} HYPE")
    print("Launch text:")
    for s in t:
        if len(s) > 2 and not s.startswith(("ipfs://", "Bipfs://")):
            print("   ", s[:160])

    warn = []
    if not any("ipfs://" in s for s in t):
        warn.append("The image isn't on IPFS: this may not have been launched from Montra's own page, which bots buy far more often.")
    for s in links:
        url = re.search(r"https?://\S+", s).group(0)
        if "?s=" in url:
            warn.append(f"{url} still has Montra's pre-filled ?s= tracking part.")
        if re.search(r"(x|twitter)\.com/", url) and want_x and want_x.rstrip("/").lower() not in url.lower():
            warn.append(f"The X link is {url}, not {want_x}.")
        if not re.search(r"(x|twitter)\.com/|t\.me/", url) and want_site and want_site.rstrip("/").lower() not in url.lower():
            warn.append(f"The website is {url}, not {want_site}.")
        stem = re.match(r"https?://(?:www\.)?([^./]+)\.[a-z]{2,10}/?$", url)
        if not want_site and stem and stem.group(1).lower() in {x.lower() for x in t if len(x) < 40}:
            warn.append(f"{url} is just the token's name as a domain (Montra's pre-fill, or a guess); check it's a site you actually run.")
    if not any(not re.search(r"(x|twitter)\.com/|t\.me/|ipfs", s) for s in links):
        warn.append("No website in the launch: launches with one drew the bigger snipers far more often.")
    if buy < FIRST_BUY_MIN:
        warn.append(f"First buy {buy:g} HYPE is below {FIRST_BUY_MIN} HYPE, the smallest any regular sniper has bought.")

    bots = first_buyers(token, block, creator)
    print(f"\nWallets that bought in the first {FIRST_BLOCKS} blocks: {len(bots)}, together {sum(bots.values()):.1f}% of supply")
    for w, p in sorted(bots.items(), key=lambda x: -x[1]):
        held = int(rpc("eth_call", [{"to": token, "data": "0x70a08231" + "0" * 24 + w[2:]}, "latest"]), 16)
        print(f"   {w}  {p:5.1f}%{'' if held else '  (already sold)'}")
    print("\nChecks:")
    for w in warn or ["Nothing looks wrong."]:
        print("   -", w)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("bots", help="which snipers are active right now")
    b.add_argument("--hours", type=float, default=2)
    r = sub.add_parser("report", help="check a launch after it happened")
    r.add_argument("token")
    r.add_argument("--x", help="the X link you meant to use")
    r.add_argument("--site", help="the website you meant to use")
    a = ap.parse_args()
    if a.cmd == "bots":
        cmd_bots(a.hours)
    else:
        cmd_report(a.token, a.x, a.site)


if __name__ == "__main__":
    main()
