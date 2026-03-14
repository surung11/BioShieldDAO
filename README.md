# BioShieldDAO

A decentralized autonomous organization deployed on the Stacks blockchain that steers conservation funding, green-initiative selection, and ecological impact rankings through community consensus. Members stake STX to gain proportional voting power and collectively govern treasury disbursements, initiative lifecycles, and on-chain governance parameters.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Governance Parameters](#governance-parameters)
  - [Proposal Types](#proposal-types)
  - [Initiative Status Codes](#initiative-status-codes)
  - [Proposal Lifecycle](#proposal-lifecycle)
- [Contract Reference](#contract-reference)
  - [Membership and Staking](#membership-and-staking)
  - [Proposal Creation](#proposal-creation)
  - [Voting](#voting)
  - [Proposal Finalization and Execution](#proposal-finalization-and-execution)
  - [Green Initiative Management](#green-initiative-management)
  - [Admin and Emergency Functions](#admin-and-emergency-functions)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [Data Maps and State Variables](#data-maps-and-state-variables)
- [Installation](#installation)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)
- [Security Considerations](#security-considerations)

---

## Overview

BioShieldDAO enables on-chain coordination of environmental conservation efforts. Any principal may join the DAO by staking STX. Their stake directly determines their voting power (1 microSTX = 1 vote). Members propose and vote on four categories of action: treasury disbursements to conservation recipients, approval of registered green initiatives, ecological impact rank assignments, and updates to governance parameters. Proposals that meet quorum and approval thresholds are subject to a timelock before execution.

---

## Features

- **Stake-weighted governance** - Voting power is proportional to each member's staked STX balance, with no separate token required.
- **Four proposal types** - Funding disbursements, initiative approvals, ecological impact rankings, and governance parameter updates are each governed by dedicated proposal paths.
- **On-chain ecological leaderboard** - Initiatives are assigned community-voted impact ranks stored in a leaderboard map (`eco-rankings`).
- **Tunable governance parameters** - Voting period, quorum percentage, approval percentage, and minimum stake are all adjustable via governance proposals without redeployment.
- **Proposal cooldown** - A per-member cooldown window (default ~1 day) prevents spam proposals.
- **Treasury cap per proposal** - No single funding proposal can request more than 30% of the current treasury balance.
- **Execution timelock** - Passed proposals must wait approximately one day after the voting window closes before they can be executed.
- **Direct initiative donations** - Any principal, whether a DAO member or not, may donate STX directly to an active initiative.
- **Emergency controls** - The contract owner can pause all new membership joins and can cancel active proposals.
- **Re-entrancy guards** - Member deactivation and proposal execution flags are set before any outbound STX transfers.

---

## Architecture

### Governance Parameters

The following parameters ship with defaults but can be changed by a passed `PARAM` proposal.

| Parameter | Default | Description |
|---|---|---|
| `min-stake` | 1,000,000 microSTX (1 STX) | Minimum STX required to join |
| `voting-period` | 1,440 blocks (~10 days) | Blocks a proposal accepts votes |
| Execution delay | 144 blocks (~1 day) | Timelock after voting closes (constant, not tunable) |
| `quorum-pct` | 20 | Minimum percentage of total voting power that must vote |
| `approval-pct` | 51 | Minimum percentage of cast votes that must be "for" |
| Max initiatives | 100 | Hard cap on registered initiatives (constant, not tunable) |
| Proposal cooldown | 144 blocks (~1 day) | Minimum blocks between proposals per member (constant) |
| Max funding per proposal | 30% | Maximum share of treasury a single proposal may request (constant) |

### Proposal Types

| Constant | Value | Effect when executed |
|---|---|---|
| `PROPOSAL-TYPE-FUNDING` | `u1` | Transfers STX from the DAO treasury to a specified recipient |
| `PROPOSAL-TYPE-INITIATIVE` | `u2` | Moves a registered initiative from `PENDING` to `ACTIVE` |
| `PROPOSAL-TYPE-RANKING` | `u3` | Assigns an ecological impact rank to an initiative |
| `PROPOSAL-TYPE-PARAM` | `u4` | Updates a tunable governance parameter |

### Initiative Status Codes

| Constant | Value | Meaning |
|---|---|---|
| `STATUS-PENDING` | `u0` | Registered, awaiting approval vote |
| `STATUS-ACTIVE` | `u1` | Approved and currently running |
| `STATUS-COMPLETED` | `u2` | Marked complete by the initiative lead |
| `STATUS-REJECTED` | `u3` | Reserved for future use |

### Proposal Lifecycle

```
register-initiative (member)
        |
        v
  STATUS-PENDING
        |
propose-initiative-approval (member)
        |
        v
  Proposal created
        |
    cast-vote (members, within voting-period blocks)
        |
        v
  finalize-proposal (anyone, after voting-period closes)
        |
      passed?
       / \
      No  Yes
      |    |
  (done)  wait EXECUTION-DELAY-BLOCKS
           |
    execute-proposal (any member)
           |
     handler dispatched:
     - Funding: STX transfer to recipient
     - Initiative: set STATUS-ACTIVE
     - Ranking: update eco-rankings map
     - Param: update governance variable
```

---

## Contract Reference

### Membership and Staking

---

#### `join-dao`

```clarity
(define-public (join-dao (stake-amount uint)) ...)
```

Joins the DAO by transferring `stake-amount` microSTX from the caller into the contract. The caller must not already be a member and `stake-amount` must meet or exceed the current `param-min-stake`. Voting power equals the staked amount. Increments `member-count`, `total-voting-power`, and `dao-treasury`.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `stake-amount` | `uint` | Amount of microSTX to stake, must be >= `param-min-stake` |

**Returns** `(ok true)` on success.

---

#### `increase-stake`

```clarity
(define-public (increase-stake (additional-amount uint)) ...)
```

Transfers additional microSTX from an existing active member into the contract, increasing their `stake` and `voting-power` by `additional-amount`. Also increments `total-voting-power` and `dao-treasury`.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `additional-amount` | `uint` | Additional microSTX to stake, must be > 0 |

**Returns** `(ok true)` on success.

---

#### `leave-dao`

```clarity
(define-public (leave-dao) ...)
```

Deactivates the caller's membership and returns their full stake to them. Sets `active` to `false` and zeros out `stake` and `voting-power` before the outbound transfer (re-entrancy protection). Decrements `member-count`, `total-voting-power`, and `dao-treasury`.

**Parameters** None.

**Returns** `(ok true)` on success.

---

### Proposal Creation

All proposal creation functions enforce:
- Caller must be an active member.
- Per-member cooldown: at least `PROPOSAL-COOLDOWN` (144) blocks must have elapsed since the caller's last proposal.

---

#### `propose-funding`

```clarity
(define-public (propose-funding
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (recipient   principal)
    (amount      uint)
  ) ...)
```

Creates a `PROPOSAL-TYPE-FUNDING` proposal to transfer `amount` microSTX to `recipient` from the DAO treasury. The requested amount must be greater than zero, must not exceed 30% of the current treasury, and must not exceed the current treasury balance.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `title` | `(string-ascii 64)` | Short human-readable title |
| `description` | `(string-ascii 256)` | Full description of the funding request |
| `recipient` | `principal` | Address that will receive the funds if proposal passes |
| `amount` | `uint` | Amount in microSTX to disburse |

**Returns** `(ok uint)` where the uint is the new proposal ID.

---

#### `propose-initiative-approval`

```clarity
(define-public (propose-initiative-approval
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (iid         uint)
  ) ...)
```

Creates a `PROPOSAL-TYPE-INITIATIVE` proposal to approve a registered green initiative, moving it from `STATUS-PENDING` to `STATUS-ACTIVE` upon execution. The referenced initiative must already exist.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `title` | `(string-ascii 64)` | Short human-readable title |
| `description` | `(string-ascii 256)` | Rationale for approving the initiative |
| `iid` | `uint` | ID of the initiative to be approved |

**Returns** `(ok uint)` where the uint is the new proposal ID.

---

#### `propose-eco-ranking`

```clarity
(define-public (propose-eco-ranking
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (iid         uint)
    (rank        uint)
  ) ...)
```

Creates a `PROPOSAL-TYPE-RANKING` proposal to assign ecological impact rank `rank` to initiative `iid`. The rank must be greater than zero. If the proposal passes and is executed, the initiative's `eco-rank` field and the `eco-rankings` leaderboard slot are both updated.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `title` | `(string-ascii 64)` | Short human-readable title |
| `description` | `(string-ascii 256)` | Justification for the proposed rank |
| `iid` | `uint` | ID of the initiative to rank |
| `rank` | `uint` | Proposed ecological impact rank (1 = highest, must be > 0) |

**Returns** `(ok uint)` where the uint is the new proposal ID.

---

#### `propose-param-update`

```clarity
(define-public (propose-param-update
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (pkey        (string-ascii 32))
    (pval        uint)
  ) ...)
```

Creates a `PROPOSAL-TYPE-PARAM` proposal to update a governance parameter. Only the following `pkey` strings are accepted: `"voting-period"`, `"quorum-pct"`, `"approval-pct"`, `"min-stake"`. Validation of the new value is enforced at execution time.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `title` | `(string-ascii 64)` | Short human-readable title |
| `description` | `(string-ascii 256)` | Rationale for the parameter change |
| `pkey` | `(string-ascii 32)` | Parameter key: one of `"voting-period"`, `"quorum-pct"`, `"approval-pct"`, `"min-stake"` |
| `pval` | `uint` | Proposed new value |

**Parameter value constraints at execution:**

| Key | Constraint |
|---|---|
| `"voting-period"` | Must be >= 144 |
| `"quorum-pct"` | Must be between 1 and 100 inclusive |
| `"approval-pct"` | Must be between 1 and 100 inclusive |
| `"min-stake"` | Must be > 0 |

**Returns** `(ok uint)` where the uint is the new proposal ID.

---

### Voting

#### `cast-vote`

```clarity
(define-public (cast-vote
    (proposal-id  uint)
    (vote-choice  (string-ascii 8))
  ) ...)
```

Records the caller's vote on an open proposal. Each member may vote once per proposal. Vote weight equals the caller's current voting power. Valid vote choices are `"for"`, `"against"`, and `"abstain"`. The vote is rejected if the proposal is cancelled, already executed, or past its `vote-end-block`.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | ID of the proposal to vote on |
| `vote-choice` | `(string-ascii 8)` | One of `"for"`, `"against"`, `"abstain"` |

**Returns** `(ok true)` on success.

---

### Proposal Finalization and Execution

#### `finalize-proposal`

```clarity
(define-public (finalize-proposal (proposal-id uint)) ...)
```

May be called by anyone after the voting window has closed (`stacks-block-height > vote-end-block`). Calculates whether quorum was met and whether the approval threshold was reached, then sets the `passed` flag on the proposal accordingly. This step is required before `execute-proposal` can succeed.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | ID of the proposal to finalize |

**Returns** `(ok bool)` where the bool indicates whether the proposal passed.

---

#### `execute-proposal`

```clarity
(define-public (execute-proposal (proposal-id uint)) ...)
```

Executes a passed proposal once the timelock has elapsed (`stacks-block-height >= execute-after`). The caller must be an active member. The proposal must be marked `passed` and not yet `executed` or `cancelled`. Dispatches to one of four internal handlers based on proposal type:

- **Funding** - Transfers microSTX to the recipient, records the disbursement in `funding-history`, and decrements `dao-treasury`.
- **Initiative** - Sets the initiative's status to `STATUS-ACTIVE` and records the approval block and supporting votes.
- **Ranking** - Updates the initiative's `eco-rank` field and sets the corresponding slot in the `eco-rankings` leaderboard.
- **Param** - Applies the validated new value to the appropriate governance data variable.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | ID of the proposal to execute |

**Returns** `(ok true)` on success.

---

### Green Initiative Management

#### `register-initiative`

```clarity
(define-public (register-initiative
    (name         (string-ascii 64))
    (description  (string-ascii 256))
    (funding-goal uint)
  ) ...)
```

Registers a new conservation or green initiative for DAO review. The caller must be an active member and becomes the initiative lead. The initiative starts with `STATUS-PENDING` and an unranked (`eco-rank = u0`) status. The total number of initiatives is capped at `MAX-INITIATIVES` (100).

**Parameters**

| Name | Type | Description |
|---|---|---|
| `name` | `(string-ascii 64)` | Name of the initiative |
| `description` | `(string-ascii 256)` | Full description of goals and methods |
| `funding-goal` | `uint` | Target funding amount in microSTX, must be > 0 |

**Returns** `(ok uint)` where the uint is the new initiative ID.

---

#### `complete-initiative`

```clarity
(define-public (complete-initiative (iid uint)) ...)
```

Marks an active initiative as completed. May only be called by the initiative's designated lead. The initiative must currently have `STATUS-ACTIVE`.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `iid` | `uint` | ID of the initiative to mark complete |

**Returns** `(ok true)` on success.

---

#### `donate-to-initiative`

```clarity
(define-public (donate-to-initiative (iid uint) (amount uint)) ...)
```

Allows any principal (member or non-member) to donate STX directly to an active initiative. The donated amount is added to the initiative's `funding-received` counter and also added to `dao-treasury`.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `iid` | `uint` | ID of the initiative to donate to (must be `STATUS-ACTIVE`) |
| `amount` | `uint` | Amount in microSTX to donate, must be > 0 |

**Returns** `(ok true)` on success.

---

### Admin and Emergency Functions

#### `cancel-proposal`

```clarity
(define-public (cancel-proposal (proposal-id uint)) ...)
```

Cancels an active proposal before its voting window closes. May only be called by the original proposer or the contract owner. The proposal must not yet be executed, already cancelled, or past its `vote-end-block`.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | ID of the proposal to cancel |

**Returns** `(ok true)` on success.

---

#### `set-dao-active`

```clarity
(define-public (set-dao-active (active bool)) ...)
```

Pauses or unpauses the DAO. When `active` is `false`, new members cannot join via `join-dao`. May only be called by the contract owner (the principal that deployed the contract).

**Parameters**

| Name | Type | Description |
|---|---|---|
| `active` | `bool` | `true` to unpause, `false` to pause |

**Returns** `(ok true)` on success.

---

### Read-Only Functions

#### `get-member-info`

```clarity
(define-read-only (get-member-info (who principal)) ...)
```

Returns the full member record for `who`, or `none` if not a member.

**Returns** `(optional { stake: uint, voting-power: uint, joined-at-block: uint, proposals-created: uint, last-proposal-block: uint, active: bool })`

---

#### `get-proposal`

```clarity
(define-read-only (get-proposal (proposal-id uint)) ...)
```

Returns the full proposal record for the given ID, or `none` if not found.

---

#### `get-vote`

```clarity
(define-read-only (get-vote (proposal-id uint) (voter principal)) ...)
```

Returns the vote record for a specific voter on a specific proposal, or `none` if that voter has not voted.

**Returns** `(optional { vote: (string-ascii 8), weight: uint, voted-block: uint })`

---

#### `get-initiative`

```clarity
(define-read-only (get-initiative (iid uint)) ...)
```

Returns the full initiative record for the given ID, or `none` if not found.

---

#### `get-eco-ranking`

```clarity
(define-read-only (get-eco-ranking (rank uint)) ...)
```

Returns the initiative ID occupying a specific leaderboard rank slot, or `none` if that slot is unoccupied.

**Returns** `(optional { initiative-id: uint })`

---

#### `get-disbursement`

```clarity
(define-read-only (get-disbursement (did uint)) ...)
```

Returns a funding disbursement record by ID, or `none` if not found.

**Returns** `(optional { proposal-id: uint, recipient: principal, amount: uint, block-disbursed: uint })`

---

#### `get-dao-stats`

```clarity
(define-read-only (get-dao-stats) ...)
```

Returns a snapshot of DAO-level state variables.

**Returns**

```clarity
{
  treasury:           uint,
  total-voting-power: uint,
  member-count:       uint,
  proposal-count:     uint,
  initiative-count:   uint,
  disbursement-count: uint,
  dao-active:         bool
}
```

---

#### `get-governance-params`

```clarity
(define-read-only (get-governance-params) ...)
```

Returns the currently active tunable governance parameters.

**Returns**

```clarity
{
  voting-period: uint,
  quorum-pct:    uint,
  approval-pct:  uint,
  min-stake:     uint
}
```

---

#### `get-proposal-status`

```clarity
(define-read-only (get-proposal-status (proposal-id uint)) ...)
```

Returns a live status snapshot for a proposal, computed against the current block height.

**Returns** `(ok { voting-open: bool, can-execute: bool, quorum-met: bool, currently-passing: bool, total-votes: uint, blocks-remaining: uint })` or `ERR-PROPOSAL-NOT-FOUND`.

---

#### `can-member-vote`

```clarity
(define-read-only (can-member-vote (proposal-id uint) (who principal)) ...)
```

Returns `true` if `who` is eligible to vote on `proposal-id` at the current block height: they must be an active member with non-zero voting power, must not have already voted, and the proposal must be open and neither cancelled nor executed.

**Returns** `bool`

---

## Error Codes

| Constant | Code | Condition |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller does not have permission for this action |
| `ERR-ALREADY-MEMBER` | `u101` | Principal is already a DAO member |
| `ERR-NOT-MEMBER` | `u102` | Principal is not an active DAO member |
| `ERR-INVALID-AMOUNT` | `u103` | Amount is zero, below minimum, or exceeds cap |
| `ERR-PROPOSAL-NOT-FOUND` | `u104` | No proposal exists with the given ID |
| `ERR-PROPOSAL-EXPIRED` | `u105` | Proposal voting window has closed |
| `ERR-PROPOSAL-ACTIVE` | `u106` | Proposal is still active (voting open or timelock pending) |
| `ERR-ALREADY-VOTED` | `u107` | Caller has already voted on this proposal |
| `ERR-VOTING-CLOSED` | `u108` | Voting window has ended or proposal is cancelled |
| `ERR-QUORUM-NOT-MET` | `u109` | Insufficient participation to meet quorum |
| `ERR-PROPOSAL-REJECTED` | `u110` | Proposal did not pass |
| `ERR-ALREADY-EXECUTED` | `u111` | Proposal has already been executed |
| `ERR-INITIATIVE-NOT-FOUND` | `u112` | No initiative exists with the given ID |
| `ERR-INITIATIVE-EXISTS` | `u113` | Initiative already registered (reserved) |
| `ERR-INSUFFICIENT-FUNDS` | `u114` | Treasury does not hold enough STX |
| `ERR-INVALID-RANK` | `u115` | Proposed rank is zero or otherwise invalid |
| `ERR-COOLDOWN-ACTIVE` | `u116` | Caller must wait before creating another proposal |
| `ERR-INVALID-PARAMETER` | `u117` | Unrecognised parameter key or out-of-range value |
| `ERR-TRANSFER-FAILED` | `u118` | STX transfer failed (reserved) |

---

## Data Maps and State Variables

### Data Variables

| Variable | Type | Description |
|---|---|---|
| `dao-treasury` | `uint` | Total microSTX held by the contract |
| `total-voting-power` | `uint` | Sum of all active members' voting power |
| `member-count` | `uint` | Number of active members |
| `proposal-count` | `uint` | Total proposals ever created |
| `initiative-count` | `uint` | Total initiatives ever registered |
| `dao-active` | `bool` | Whether the DAO accepts new members |
| `param-voting-period` | `uint` | Current voting period in blocks |
| `param-quorum-pct` | `uint` | Current quorum threshold percentage |
| `param-approval-pct` | `uint` | Current approval threshold percentage |
| `param-min-stake` | `uint` | Current minimum stake to join |
| `disbursement-count` | `uint` | Total disbursements ever executed |

### Data Maps

| Map | Key | Description |
|---|---|---|
| `members` | `{ member: principal }` | Member records including stake and voting power |
| `proposals` | `{ proposal-id: uint }` | All proposal data and vote tallies |
| `votes` | `{ proposal-id: uint, voter: principal }` | Individual vote records |
| `initiatives` | `{ initiative-id: uint }` | Green initiative registry |
| `eco-rankings` | `{ rank: uint }` | Leaderboard mapping rank slots to initiative IDs |
| `funding-history` | `{ disbursement-id: uint }` | Record of all executed funding disbursements |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for frontend tooling)
- [Stacks CLI](https://github.com/hirosystems/stacks.js) (optional, for mainnet deployment)

### Install Clarinet

**macOS (Homebrew)**

```bash
brew install clarinet
```

**Linux / Windows (via installer script)**

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.clarinet.dev | sh
```

**Verify installation**

```bash
clarinet --version
```

### Clone and Set Up the Project

```bash
git clone https://github.com/your-org/bioshield-dao.git
cd bioshield-dao
```

Place the contract file at:

```
contracts/bioshield-dao.clar
```

If you are starting from scratch, initialise a Clarinet project first:

```bash
clarinet new bioshield-dao
cd bioshield-dao
```

Then copy `bioshield-dao.clar` into the `contracts/` directory and register it in `Clarinet.toml`:

```toml
[contracts.bioshield-dao]
path = "contracts/bioshield-dao.clar"
clarity_version = 3
epoch = "3.0"
```

### Run Tests

Write tests in `tests/bioshield-dao.test.ts` using the Clarinet SDK, then run:

```bash
clarinet test
```

### Open the REPL

```bash
clarinet console
```

Within the REPL you can interact with the contract directly:

```clarity
(contract-call? .bioshield-dao join-dao u1000000)
```

---

## Deployment

### Testnet (Stacks Testnet)

1. **Fund a testnet wallet** - Obtain testnet STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. **Set your deployer address** - Export your mnemonic or private key into your environment. Never commit secrets to version control.

   ```bash
   export DEPLOYER_MNEMONIC="your twelve word mnemonic phrase here"
   ```

3. **Deploy using Clarinet**

   ```bash
   clarinet deployments generate --testnet
   clarinet deployments apply --testnet
   ```

   Clarinet will display the deployed contract identifier in the form `ST1XXXX.bioshield-dao`.

4. **Verify on the explorer** - Navigate to [explorer.hiro.so](https://explorer.hiro.so/?chain=testnet) and search for your contract identifier.

### Mainnet

> Audit the contract thoroughly before mainnet deployment. Stacks transactions are irreversible.

1. **Prepare a funded mainnet wallet** with enough STX to cover deployment fees.

2. **Generate a mainnet deployment plan**

   ```bash
   clarinet deployments generate --mainnet
   ```

   Review the generated plan in `deployments/default.mainnet-plan.yaml`.

3. **Apply the deployment**

   ```bash
   clarinet deployments apply --mainnet
   ```

4. **Confirm the transaction** on [explorer.hiro.so](https://explorer.hiro.so/).

### Post-Deployment Checklist

- Verify `get-dao-stats` returns sensible initial values.
- Confirm `get-governance-params` reflects the expected defaults.
- Call `join-dao` with at least the minimum stake from a test account and confirm membership.
- Submit a test proposal and complete a full voting and execution cycle on testnet before announcing mainnet availability.

---

## Usage Examples

The following examples use the Clarinet REPL syntax. Replace wallet aliases with actual principals for on-chain interaction.

**Join the DAO with a 10 STX stake**

```clarity
(contract-call? .bioshield-dao join-dao u10000000)
```

**Register a green initiative**

```clarity
(contract-call? .bioshield-dao register-initiative
  "Amazon Reforestation Drive"
  "Plant 500,000 native trees across degraded Amazon basin sectors."
  u50000000000
)
```

**Propose approval of initiative ID 1**

```clarity
(contract-call? .bioshield-dao propose-initiative-approval
  "Approve Amazon Reforestation Drive"
  "This initiative meets our ecological criteria and has verifiable milestones."
  u1
)
```

**Vote in favour of proposal ID 1**

```clarity
(contract-call? .bioshield-dao cast-vote u1 "for")
```

**Check live proposal status**

```clarity
(contract-call? .bioshield-dao get-proposal-status u1)
```

**Finalize voting after the window closes**

```clarity
(contract-call? .bioshield-dao finalize-proposal u1)
```

**Execute proposal after the timelock**

```clarity
(contract-call? .bioshield-dao execute-proposal u1)
```

**Propose a funding disbursement of 5 STX**

```clarity
(contract-call? .bioshield-dao propose-funding
  "Q1 Reforestation Grant"
  "Initial tranche for the Amazon Reforestation Drive lead team."
  'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ
  u5000000
)
```

**Donate 2 STX to active initiative ID 1**

```clarity
(contract-call? .bioshield-dao donate-to-initiative u1 u2000000)
```

**Propose updating the quorum threshold to 25%**

```clarity
(contract-call? .bioshield-dao propose-param-update
  "Increase quorum to 25%"
  "Higher quorum ensures broader participation before decisions pass."
  "quorum-pct"
  u25
)
```

---

## Security Considerations

**Re-entrancy protection** - Both `leave-dao` and `execute-funding-proposal` modify state (deactivating the member or marking the proposal executed) before making outbound STX transfers. Do not alter this ordering.

**Treasury cap** - The 30% per-proposal funding cap is a constant and cannot be changed via governance. Verify this constant before deployment if a different cap is desired.

**Contract owner privilege** - `CONTRACT-OWNER` is captured at deploy time as `tx-sender`. This address can pause the DAO and cancel proposals. Use a multi-sig principal for the deployer if possible, or plan to transfer control via a governance proposal pattern in future upgrades.

**Integer division truncation** - Quorum and approval checks use integer division. Threshold percentages close to the boundary may behave unexpectedly at very low total-voting-power values. Test edge cases in the REPL before deployment.

**Voting power snapshot** - Voting power is read at the time of `cast-vote`, not at proposal creation. Members who increase their stake after a proposal is created gain higher weight on that proposal. Design incentive structures accordingly.

**No upgrade path** - Clarity contracts are immutable once deployed. Governance parameter updates are available on-chain, but logic changes require redeployment of a new contract and migration of state.

**Timelock constant** - The `EXECUTION-DELAY-BLOCKS` value of 144 is a compile-time constant, not a governance parameter. It cannot be changed without redeployment.