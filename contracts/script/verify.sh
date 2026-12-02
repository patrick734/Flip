#!/usr/bin/env bash
# Verifies Flip's contracts on the Elysium explorer (Blockscout).
#
#   OWNER=0x… ./script/verify.sh <vault> <game>
# TREASURY, CUT_BPS and MIN_STAKE default to what the deploy script used (OWNER, 250, 0.01 HYPE).
set -euo pipefail
cd "$(dirname "$0")/.."
VAULT=${1:?Usage: OWNER=0x… ./script/verify.sh <vault> <game>}
GAME=${2:?}
OWNER=${OWNER:?Set OWNER to the owner (the deployer by default)}
TREASURY=${TREASURY:-$OWNER}
V=(--chain 99901 --verifier blockscout --verifier-url https://elysium.kinetiq.xyz/api/ --watch)
forge verify-contract "$VAULT" src/FlipFeeVault.sol:FlipFeeVault "${V[@]}" --constructor-args "$(cast abi-encode 'constructor(address,address)' "$OWNER" "$TREASURY")"
forge verify-contract "$GAME" src/FlipGame.sol:FlipGame "${V[@]}" --constructor-args "$(cast abi-encode 'constructor(address,address,uint16,uint256)' "$OWNER" "$VAULT" "${CUT_BPS:-250}" "${MIN_STAKE:-10000000000000000}")"
