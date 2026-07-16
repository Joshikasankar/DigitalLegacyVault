# Vault Ledger — Frontend (v2)

A single-file dashboard for the Digital Legacy Vault, now with:
- **Automatic role detection** — connecting your wallet routes you to an
  Owner view or a Guardian view based on your address
- **Create Vault onboarding** — brand-new owners get a form to deploy their
  own vault (beneficiary, 3 guardians, grace period, inactivity timeout)
- **Secure Documents panel** — owners can store files, encrypted in the
  browser with a passphrase they choose

No build step. Just a browser with MetaMask and a local static server.

## 1. One-time setup: enable "Create Vault" deploys

Deploying a brand-new contract from the browser needs the compiled
**bytecode**, not just the address. Get it from your project:

1. Make sure you've run `npm run compile` (or `npm test`, which compiles
   automatically) at least once in the main project folder.
2. Open this file: `artifacts/contracts/DigitalLegacyVault.sol/DigitalLegacyVault.json`
3. Find the `"bytecode"` field — a very long string starting with `0x`.
4. Copy the whole thing.
5. Open `frontend/index.html`, find this line near the top of the `<script>` block:
   ```javascript
   const CONTRACT_BYTECODE = "PASTE_BYTECODE_HERE";
   ```
   Replace `"PASTE_BYTECODE_HERE"` with the string you copied (keep the quotes).

If you skip this step, everything still works **except** the "Deploy My
Vault" button — you can still open an already-deployed vault by pasting its
address on the landing page.

## 2. Serve the file

In VS Code: right-click `index.html` → **Open with Live Server** (install
the Live Server extension first if you don't have it).

Confirm the address bar shows `http://127.0.0.1:...` — not `file://...`.
Wallet connections don't work from `file://` pages.

## 3. Connect MetaMask to your local Hardhat node

- Add network: name `Hardhat Local`, RPC URL `http://127.0.0.1:8545`, chain ID `31337`
- Import test accounts from Terminal 1's (`npm run node`) printed private keys

## 4. How the flows work

**New owner (no vault yet):**
1. Connect wallet on the landing page
2. Since no vault is associated with this address yet, click the **Owner**
   card (or it happens automatically) to open **Create Your Vault**
3. Fill in beneficiary + 3 guardian addresses + grace period + inactivity
   timeout, click **Deploy My Vault**, confirm in MetaMask
4. You land on your Owner Dashboard — copy the vault address shown in the
   banner and share it with your guardians

**Returning owner:**
- Connect wallet — the app remembers your vault (stored locally in this
  browser) and takes you straight to your dashboard

**Guardian:**
- Get the vault address from the owner
- On the landing page, paste it into **"Have a specific vault address?"**
  and click **Open This Vault**
- If your connected wallet matches one of the 3 guardian addresses, you get
  the Guardian view — voting enabled, check-in and document upload
  disabled/hidden

## 5. The Secure Documents panel (owner only)

- Click **Upload**, choose a file, set a passphrase when prompted
- The file is encrypted in your browser (AES-GCM) before being stored
- To download later, you'll be asked for the same passphrase to decrypt

**Important limitations to know:**
- Documents are stored in this browser's local storage only — not on the
  blockchain, not on a server. Clearing browser data deletes them.
- There's no password recovery — if you forget the passphrase, the file
  can't be decrypted.
- This is a simplified stand-in for a real off-chain storage system (like
  IPFS + on-chain hash references), which would be the next real upgrade
  if this ever needs to be more durable than "the browser I built it in."

## 6. Notes on the local vault registry

The app keeps a small list of vault addresses this browser has seen
(`localStorage["vaultRegistry"]`), just so returning owners/guardians don't
have to re-paste the address every time. This is purely a browser-side
convenience — it isn't shared between devices or people. A guardian on a
different computer needs the address from the owner at least once.
