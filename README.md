# TalentVault

Creative talent selection protocol with reputation-weighted voting for performance opportunity allocation, written in Clarity 2+ for the Stacks blockchain.

---

## Overview

TalentVault enables curators to create performance opportunities, accept talent applications, and run community-driven selection processes where votes are weighted by the voter's on-chain reputation. The higher a voter's accumulated reputation, the more influence their vote carries. Curators retain final selection authority, allowing artistic judgment to complement quantitative scores.

---

## Features

- **Talent registration and profiles** with display name, specialty, and portfolio tracking
- **Reputation tiers** (Bronze, Silver, Gold, Platinum) that automatically upgrade based on earned reputation
- **Portfolio submission** linked to registered talent profiles
- **Curator-managed opportunities** with configurable voting windows and selection caps
- **Reputation-weighted voting** where vote scores are multiplied by the voter's tier weight
- **Curator selection** informed by weighted scores but not constrained by them
- **Opportunity finalization** to lock records after selection is complete
- **Completion tracking** with additional reputation rewards for delivered performances
- **Full read-only query surface** for off-chain frontends and indexers

---

## Reputation System

Reputation is earned through participation. Tier thresholds and vote weight multipliers are fixed at deploy time.

| Tier     | Minimum Reputation | Vote Weight |
|----------|--------------------|-------------|
| Bronze   | 0                  | 1.0x        |
| Silver   | 500                | 1.5x        |
| Gold     | 1,500              | 2.5x        |
| Platinum | 5,000              | 4.0x        |

Weights are stored scaled by 10 to avoid fractional arithmetic. A Platinum voter giving a score of 80 contributes `(80 * 40) / 10 = 320` weighted score units.

### Reputation Rewards

| Action                    | Reputation Granted |
|---------------------------|--------------------|
| Register as talent        | 100                |
| Submit a portfolio        | 50                 |
| Receive a vote            | 20                 |
| Be selected for an opportunity | 200           |
| Complete a performance    | 300                |
| Cast a vote               | 10                 |

---

## Contract Functions

### Talent Registration

#### `register-talent`
```
(register-talent (display-name (string-ascii 64)) (specialty (string-ascii 64)))
```
Registers the caller as a talent. Awards 100 reputation on success. Reverts if already registered or if either parameter is empty.

#### `update-talent-profile`
```
(update-talent-profile (display-name (string-ascii 64)) (specialty (string-ascii 64)))
```
Updates the caller's display name and specialty. Caller must be a registered talent.

#### `deactivate-talent`
```
(deactivate-talent)
```
Marks the caller's talent profile as inactive. Inactive talents cannot apply to opportunities or cast votes.

---

### Portfolio Management

#### `submit-portfolio`
```
(submit-portfolio
  (title       (string-ascii 128))
  (description (string-ascii 512))
  (category    (string-ascii 64))
  (media-hash  (string-ascii 64)))
```
Creates a portfolio entry linked to the caller's talent profile. Awards 50 reputation. Returns the new portfolio ID. Caller must be an active registered talent.

---

### Curator Management

#### `add-curator`
```
(add-curator (curator principal))
```
Grants curator privileges to a principal. Contract owner only.

#### `remove-curator`
```
(remove-curator (curator principal))
```
Revokes curator privileges. Contract owner only.

---

### Opportunity Management

#### `create-opportunity`
```
(create-opportunity
  (title             (string-ascii 128))
  (description       (string-ascii 512))
  (category          (string-ascii 64))
  (max-selections    uint)
  (vote-open-height  uint)
  (vote-close-height uint))
```
Creates a new performance opportunity. Voting window is defined by Stacks block heights. `vote-open-height` must be in the future; `vote-close-height` must be after `vote-open-height`. Returns the new opportunity ID. Curators and contract owner only.

#### `cancel-opportunity`
```
(cancel-opportunity (opportunity-id uint))
```
Deactivates an opportunity before it is finalized. The opportunity creator or contract owner may cancel.

---

### Applications

#### `apply-to-opportunity`
```
(apply-to-opportunity (opportunity-id uint) (portfolio-id uint))
```
Submits an application for a talent to an opportunity, citing one of their own portfolios. Applications must be submitted before the voting window opens. Each talent may apply once per opportunity.

---

### Voting

#### `cast-vote`
```
(cast-vote (opportunity-id uint) (talent principal) (score uint))
```
Casts a reputation-weighted vote on an applicant. `score` must be between 1 and 100 inclusive. Effective weighted score is `score * voter_weight / 10`. Constraints:
- Voting window must be open
- Caller must be a registered, active talent
- No self-voting
- One vote per voter per talent per opportunity

Awards 20 reputation to the talent being voted on and 10 reputation to the voter. Returns the weighted score applied.

---

### Selection and Finalization

#### `select-talent`
```
(select-talent (opportunity-id uint) (talent principal))
```
Marks a talent as selected for an opportunity. Voting must have closed. Curators and contract owner only. Awards 200 reputation and increments the talent's `opportunities-won` counter. Selection is capped at `max-selections`.

#### `finalize-opportunity`
```
(finalize-opportunity (opportunity-id uint))
```
Locks the opportunity to prevent further selections. Voting must have closed. Curators and contract owner only.

#### `mark-completed`
```
(mark-completed (opportunity-id uint) (talent principal))
```
Records that a selected talent has delivered the performance. Awards 300 reputation and increments the talent's `opportunities-completed` counter. Curators and contract owner only.

---

### Read-Only Functions

| Function | Parameters | Returns |
|---|---|---|
| `get-talent` | `talent: principal` | Talent profile or `none` |
| `get-portfolio` | `portfolio-id: uint` | Portfolio entry or `none` |
| `get-talent-portfolio-id` | `talent: principal`, `index: uint` | Portfolio ID at index or `none` |
| `get-opportunity` | `opportunity-id: uint` | Opportunity record or `none` |
| `get-application` | `opportunity-id: uint`, `talent: principal` | Application record or `none` |
| `get-vote` | `opportunity-id: uint`, `voter: principal`, `talent: principal` | Vote record or `none` |
| `get-selection` | `opportunity-id: uint`, `talent: principal` | Selection record or `none` |
| `get-applicant-at` | `opportunity-id: uint`, `index: uint` | Talent principal at index or `none` |
| `get-applicant-count` | `opportunity-id: uint` | Applicant count |
| `get-talent-tier` | `talent: principal` | Tier constant or error |
| `get-talent-reputation` | `talent: principal` | Reputation value or error |
| `get-voter-weight` | `voter: principal` | Scaled weight value or error |
| `is-voting-open` | `opportunity-id: uint` | `true` if window is currently active |
| `has-voted` | `opportunity-id: uint`, `voter: principal`, `talent: principal` | `true` if vote exists |
| `get-tier-info` | `rep: uint` | Tier and weight for any reputation value |
| `get-platform-stats` | none | Total talents, opportunities, and next IDs |

---

## Error Codes

| Code | Constant | Meaning |
|------|----------|---------|
| u100 | ERR-NOT-AUTHORIZED | Caller lacks permission |
| u101 | ERR-ALREADY-REGISTERED | Talent already registered |
| u102 | ERR-NOT-REGISTERED | Talent not found |
| u103 | ERR-OPPORTUNITY-NOT-FOUND | Opportunity does not exist |
| u104 | ERR-ALREADY-VOTED | Duplicate vote attempt |
| u105 | ERR-VOTING-CLOSED | Voting window has closed or selection is finalized |
| u106 | ERR-VOTING-OPEN | Action requires voting to be closed or not yet open |
| u107 | ERR-INVALID-SCORE | Score outside 1–100 range |
| u108 | ERR-ZERO-REPUTATION | Reserved |
| u109 | ERR-OPPORTUNITY-FULL | Max selections already reached |
| u110 | ERR-ALREADY-SELECTED | Talent already selected or application duplicate |
| u111 | ERR-NOT-SELECTED | No selection record found |
| u112 | ERR-INVALID-PARAM | Empty string or zero value parameter |
| u113 | ERR-OPPORTUNITY-INACTIVE | Opportunity has been deactivated |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for Clarinet's testing runtime)

### Setup

```bash
# Install Clarinet via Homebrew (macOS/Linux)
brew install clarinet

# Or via the install script
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar -xz
sudo mv clarinet /usr/local/bin

# Clone the repository
git clone <repository-url>
cd talentvault

# Verify Clarinet recognizes the project
clarinet check
```

The `clarinet check` command parses and type-checks all Clarity contracts. All checks must pass before deployment.

---

## Running Tests

```bash
# Run all tests
clarinet test

# Run tests with verbose output
clarinet test --watch
```

---

## Local Development

```bash
# Launch a local Stacks devnet with the contract pre-deployed
clarinet devnet start
```

The devnet console exposes a REPL where you can call contract functions directly:

```bash
clarinet console
```

Example REPL session:

```clarity
;; Register a talent
(contract-call? .talentvault register-talent "Alice Rivera" "Visual Art")

;; Submit a portfolio
(contract-call? .talentvault submit-portfolio
  "Neon Futures"
  "A series exploring post-digital aesthetics"
  "Visual Art"
  "QmYwAPJzv5CZsnA625s3Xf2nemtYgPpHdWEz79ojWnPbdG")

;; Query the talent profile
(contract-call? .talentvault get-talent tx-sender)
```

---

## Deployment

### Testnet

```bash
# Set your deployer wallet mnemonic in .env or export it
export STACKS_MNEMONIC="your twelve word mnemonic phrase here"

# Deploy to Stacks testnet
clarinet deployments apply --testnet --generate-missing

# Alternatively, using the Stacks CLI directly
stx deploy_contract talentvault ./contracts/talentvault.clar 2000 0 --testnet
```

### Mainnet

```bash
# Confirm the deployment plan first (dry run)
clarinet deployments apply --mainnet --dry-run

# Apply the deployment
clarinet deployments apply --mainnet
```

Deployment costs are paid in STX. Ensure the deployer account holds sufficient STX to cover both the transaction fee and contract deployment cost, which scales with contract size.

After deployment, record the contract principal (deployer address + contract name, e.g. `SP1ABC...XYZ.talentvault`). This principal is required in all client-side `contract-call?` invocations.

---

## Typical Workflow

1. **Contract owner** deploys the contract and adds curator addresses via `add-curator`.
2. **Talents** call `register-talent` and build reputation by submitting portfolios and participating in votes.
3. **Curators** create opportunities via `create-opportunity`, specifying voting window block heights and the maximum number of selections.
4. **Talents** apply before the voting window opens using `apply-to-opportunity`, referencing one of their portfolios.
5. **Registered talents** cast votes during the voting window via `cast-vote`. Higher-tier voters contribute greater weighted scores.
6. After `vote-close-height` is reached, **curators** review weighted scores and call `select-talent` for each winner.
7. **Curators** call `finalize-opportunity` to lock the record.
8. Upon performance delivery, **curators** call `mark-completed` to award the talent their completion reputation bonus.

---

## License

MIT