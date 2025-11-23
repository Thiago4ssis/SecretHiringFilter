# VeilHire — Private Hiring on Zama FHEVM

**VeilHire** is a privacy‑preserving hiring dApp. Employers upload **encrypted job criteria**; candidates submit **encrypted resume metrics**; the smart contract evaluates the match **without revealing** either rules or inputs and stores an **encrypted verdict** (PASS/FAIL). Decryption is granted only to the candidate and the employer via **EIP‑712 User Decrypt**.


---

## Why this matters

* **No resume exposure**: raw metrics never leave the browser unencrypted.
* **No rule leakage**: job thresholds are stored as ciphertexts on‑chain.
* **On‑chain trust**: comparisons run on Zama FHEVM; result is a ciphertext (ebool).
* **Scoped decryption**: only candidate + employer can reveal the verdict; optional public audit.

---

## Architecture

* **Smart contract**: `SecretHiringFilter.sol` (constructor without args).

  * Uses only official FHEVM library: `@fhevm/solidity/lib/FHE.sol` and `SepoliaConfig`.
  * Rules & metrics: `euint16` fields; verdict: `ebool`.
  * Core functions:

    * `upsertJobRulesEncrypted(uint256 jobId, externalEuint16[4], bytes proof)`
    * `applyAndCheck(uint256 jobId, bytes32 applicationId, externalEuint16[4], bytes proof)`
    * `getJobRuleHandles(uint256 jobId)` / `makeJobRulesPublic(uint256 jobId)`
    * `getVerdictHandle(bytes32 applicationId)` / `makeVerdictPublic(bytes32 applicationId)`
* **Frontend**: single static HTML + ES modules.

  * Relayer SDK **0.2.0** (CDN) for encryption + userDecrypt.
  * Ethers v6 (CDN) for wallet/ABI.
  * Distinct UI layout (left vertical nav, 4‑panel workbench, bottom logs).

---

## Features

* 🔒 **Hidden criteria** (minYears, maxGapMonths, minSkills, minEdu) — encrypted per `jobId`.
* 🧑‍💼 **Private application** — candidate encrypts years/gap/skills/education and submits.
* 🧮 **FHE comparisons on‑chain** — PASS/FAIL as encrypted `ebool`.
* 🔑 **User Decrypt (EIP‑712)** — candidate & employer can reveal outcome locally.
* 🧾 **Audit mode** — optional public decrypt for demos.
* 🧰 **Relayer SDK 0.2.0** primitives: `createInstance`, `createEncryptedInput().add16(...)`, `userDecrypt(...)`.

---

## Getting Started

### Prerequisites

* Node.js ≥ 18, a static file server (e.g., `serve`/`http-server`).
* MetaMask (EIP‑1193) connected to **Sepolia**.

### Install (workspace)

```bash
pnpm install   # or npm i / yarn
```

### Run the frontend

```bash
# serve static files
npx serve frontend/public
# or
npx http-server frontend/public -p 8080
```

Open the printed URL (e.g., [http://localhost:8080](http://localhost:8080)) and click **Connect**.

> The app will request a network switch to **Sepolia (0xaa36a7)** if needed.

### Compile/Deploy (optional)

If you want to re‑deploy contracts:

```bash
npx hardhat clean
npx hardhat compile
npx hardhat deploy --network sepolia
```

The repo includes a universal Hardhat‑Deploy script (constructor args not required).

---

## Usage

### Employer — seal criteria

1. Panel **Job Rules · Encrypt & Publish** → set `Job ID` and four thresholds (uint16).
2. Click **Seal Rules** → values are encrypted locally and sent as a single batch.
3. **Audit Handles** shows `bytes32` handles; **Make Public** toggles public decrypt (demo).

### Candidate — apply privately

1. Panel **Compose Application · Encrypt** → enter `Job ID`, **Application Salt** (or leave empty for auto).
2. Fill 4 metrics; click **Seal Input** → encryption happens locally.
3. Click **Submit Application** → contract stores encrypted verdict; event contains handle.

### Reveal outcome

* Panel **Outcome · Reveal** → **Reveal Outcome**. The app builds an EIP‑712 request, asks the wallet to sign, and calls `userDecrypt`. You’ll see **PASS** or **FAIL**.

### Employer quick lookup

* Panel **Employer Lookup · Fetch Handle** → input candidate’s **Application Salt** → **Fetch Handle** to retrieve the encrypted handle for your local decrypt flow.

---

## File Map

* `frontend/public/index.html` — full UI + logic (ESM):

  * imports Relayer SDK **0.2.0** from Zama CDN,
  * imports Ethers v6 from jsDelivr,
  * contains console timelines for every stage (encrypt → staticCall → tx → event → EIP‑712 → decrypt).
* `contracts/SecretHiringFilter.sol` — FHEVM contract.

---

## License


