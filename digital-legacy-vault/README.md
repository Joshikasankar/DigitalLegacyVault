# Digital Legacy Vault

A blockchain-based digital inheritance vault. Owner deposits ETH; if the
owner becomes unreachable, the funds are released to a designated
beneficiary — but only under safeguards designed to prevent mistakes,
false alarms, and abuse.

## Features

1. **Guardian Consensus (2-of-3)** — Release only starts after 2 of the
   3 designated guardians vote. A single guardian voting alone (mistake,
   compromise, or bad faith) cannot trigger anything.
2. **Grace Period** — Once consensus is reached, a countdown (default 7
   days) begins. The owner can cancel at any time during this window by
   simply calling `cancelRelease()` (proves they're alive/reachable).
3. **Fallback Timeout** — If guardians are lost, unresponsive, or the
   owner never set any up, anyone can call `triggerFallback()` once the
   owner hasn't checked in for the configured inactivity period (default
   180 days). This still respects the grace period afterward.
4. **Emergency Pause** — Owner OR any single guardian can instantly pause
   all state-changing functions if something looks suspicious (e.g. a
   guardian key looks compromised, or votes are happening unexpectedly).
   Only the owner can unpause, so pause can't be used to grief or be
   casually undone by a compromised account.

## Project structure

```
digital-legacy-vault/
├── contracts/
│   └── DigitalLegacyVault.sol   # main contract
├── test/
│   └── DigitalLegacyVault.test.js
├── scripts/
│   └── deploy.js
├── hardhat.config.js
├── package.json
└── .env.example
```

## Setup

```bash
# 1. Install dependencies
npm install

# 2. Copy env template and fill in your values (only needed for testnet deploy)
cp .env.example .env

# 3. Compile
npm run compile

# 4. Run the full test suite
npm test
```

## Local deployment (Hardhat network)

```bash
# Terminal 1: start a local node
npm run node

# Terminal 2: deploy to it
npm run deploy:local
```

Before deploying, edit `scripts/deploy.js` and set:
- `BENEFICIARY_ADDRESS`
- `GUARDIANS` (exactly 3 addresses)
- `GRACE_PERIOD_SECONDS` / `INACTIVITY_PERIOD_SECONDS` if you want values
  other than the 7-day / 180-day defaults

## Testnet deployment (Sepolia)

Fill in `.env` with an RPC URL (Alchemy/Infura) and a funded test wallet's
private key, then:

```bash
npm run deploy:sepolia
```

## Contract interaction cheat sheet

| Function | Caller | Purpose |
|---|---|---|
| `checkIn()` | owner | Proof of life; resets inactivity clock, cancels pending release |
| `voteToRelease()` | guardian | Vote to begin the release process |
| `cancelRelease()` | owner | Cancel a pending release during the grace period |
| `executeRelease()` | anyone | Send funds to beneficiary once grace period has passed |
| `triggerFallback()` | anyone | Start release via dead-man's-switch if owner inactive too long |
| `emergencyPause()` | owner or guardian | Freeze the contract |
| `unpause()` | owner | Resume normal operation |
| `updateBeneficiary(addr)` | owner | Change beneficiary |
| `replaceGuardian(old, new)` | owner | Swap out a guardian |

## Security notes / next steps

- This contract handles native ETH only. Extending to ERC-20/721 assets
  means adding token transfer logic (and approvals) alongside the ETH path.
- Consider a professional audit before mainnet deployment — this is a
  funds-custody contract.
- Consider pairing with a legal will/testament referencing the vault
  address, since courts don't automatically treat a smart contract as an
  estate document.
- The frontend (React + wagmi/ethers) should read `timeUntilFallback()`,
  `timeUntilReleasable()`, `paused()`, and `releaseRequestedAt()` to show
  live status to the owner and guardians.
