;; BioShieldDAO
;; A decentralized autonomous organization that steers conservation funding,
;; green-initiative selection, and ecological impact rankings through
;; community consensus on the Stacks blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-ALREADY-MEMBER         (err u101))
(define-constant ERR-NOT-MEMBER             (err u102))
(define-constant ERR-INVALID-AMOUNT         (err u103))
(define-constant ERR-PROPOSAL-NOT-FOUND     (err u104))
(define-constant ERR-PROPOSAL-EXPIRED       (err u105))
(define-constant ERR-PROPOSAL-ACTIVE        (err u106))
(define-constant ERR-ALREADY-VOTED          (err u107))
(define-constant ERR-VOTING-CLOSED          (err u108))
(define-constant ERR-QUORUM-NOT-MET         (err u109))
(define-constant ERR-PROPOSAL-REJECTED      (err u110))
(define-constant ERR-ALREADY-EXECUTED       (err u111))
(define-constant ERR-INITIATIVE-NOT-FOUND   (err u112))
(define-constant ERR-INITIATIVE-EXISTS      (err u113))
(define-constant ERR-INSUFFICIENT-FUNDS     (err u114))
(define-constant ERR-INVALID-RANK           (err u115))
(define-constant ERR-COOLDOWN-ACTIVE        (err u116))
(define-constant ERR-INVALID-PARAMETER      (err u117))
(define-constant ERR-TRANSFER-FAILED        (err u118))

;; Governance parameters (defaults -- adjustable by DAO via proposals)
(define-constant MIN-STAKE-AMOUNT         u1000000)   ;; 1 STX in microSTX
(define-constant VOTING-PERIOD-BLOCKS     u1440)      ;; ~10 days at 10 min/block
(define-constant EXECUTION-DELAY-BLOCKS  u144)        ;; ~1 day timelock
(define-constant QUORUM-THRESHOLD-PCT    u20)         ;; 20% of total voting power
(define-constant APPROVAL-THRESHOLD-PCT  u51)         ;; simple majority
(define-constant MAX-INITIATIVES         u100)
(define-constant PROPOSAL-COOLDOWN       u144)        ;; blocks between proposals per member
(define-constant MAX-FUNDING-PCT         u30)         ;; max 30% of treasury per proposal

;; Proposal types
(define-constant PROPOSAL-TYPE-FUNDING    u1)
(define-constant PROPOSAL-TYPE-INITIATIVE u2)
(define-constant PROPOSAL-TYPE-RANKING   u3)
(define-constant PROPOSAL-TYPE-PARAM     u4)

;; Initiative status codes
(define-constant STATUS-PENDING   u0)
(define-constant STATUS-ACTIVE    u1)
(define-constant STATUS-COMPLETED u2)
(define-constant STATUS-REJECTED  u3)

;; ============================================================
;; DATA VARIABLES
;; ============================================================

(define-data-var dao-treasury         uint u0)
(define-data-var total-voting-power   uint u0)
(define-data-var member-count         uint u0)
(define-data-var proposal-count       uint u0)
(define-data-var initiative-count     uint u0)
(define-data-var dao-active           bool true)

;; On-chain tunable governance parameters
(define-data-var param-voting-period  uint VOTING-PERIOD-BLOCKS)
(define-data-var param-quorum-pct     uint QUORUM-THRESHOLD-PCT)
(define-data-var param-approval-pct   uint APPROVAL-THRESHOLD-PCT)
(define-data-var param-min-stake      uint MIN-STAKE-AMOUNT)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Member registry
(define-map members
  { member: principal }
  {
    stake:               uint,   ;; microSTX staked
    voting-power:        uint,   ;; equals stake (1 microSTX = 1 vote)
    joined-at-block:     uint,
    proposals-created:   uint,
    last-proposal-block: uint,
    active:              bool
  }
)

;; Proposals
(define-map proposals
  { proposal-id: uint }
  {
    proposer:        principal,
    proposal-type:   uint,
    title:           (string-ascii 64),
    description:     (string-ascii 256),
    created-at:      uint,
    vote-end-block:  uint,
    execute-after:   uint,
    votes-for:       uint,
    votes-against:   uint,
    votes-abstain:   uint,
    executed:        bool,
    passed:          bool,
    cancelled:       bool,
    ;; Payload fields (used depending on proposal-type)
    funding-target:  (optional principal),       ;; FUNDING: recipient
    funding-amount:  (optional uint),            ;; FUNDING: microSTX
    initiative-id:   (optional uint),            ;; INITIATIVE / RANKING ref
    new-rank:        (optional uint),            ;; RANKING: proposed rank
    param-key:       (optional (string-ascii 32)), ;; PARAM: which param
    param-value:     (optional uint)             ;; PARAM: new value
  }
)

;; Vote records -- one vote per member per proposal
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote:        (string-ascii 8),   ;; "for", "against", "abstain"
    weight:      uint,
    voted-block: uint
  }
)

;; Green initiatives registry
(define-map initiatives
  { initiative-id: uint }
  {
    name:             (string-ascii 64),
    description:      (string-ascii 256),
    lead:             principal,
    status:           uint,
    eco-rank:         uint,   ;; 1 = highest impact, 0 = unranked
    funding-goal:     uint,
    funding-received: uint,
    added-at:         uint,
    approved-at:      uint,
    votes-to-approve: uint
  }
)

;; Ecological impact rankings leaderboard (rank slot -> initiative-id)
(define-map eco-rankings
  { rank: uint }
  { initiative-id: uint }
)

;; Funding disbursement history
(define-map funding-history
  { disbursement-id: uint }
  {
    proposal-id:     uint,
    recipient:       principal,
    amount:          uint,
    block-disbursed: uint
  }
)
(define-data-var disbursement-count uint u0)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-member (who principal))
  (match (map-get? members { member: who })
    info (get active info)
    false
  )
)

(define-private (get-voting-power (who principal))
  (match (map-get? members { member: who })
    info (if (get active info) (get voting-power info) u0)
    u0
  )
)

(define-private (check-quorum (votes-cast uint))
  (let (
    (tvp      (var-get total-voting-power))
    (qpct     (var-get param-quorum-pct))
  )
    (if (is-eq tvp u0)
      false
      (>= (/ (* votes-cast u100) tvp) qpct)
    )
  )
)

(define-private (check-approval (votes-for uint) (votes-cast uint))
  (let ((apct (var-get param-approval-pct)))
    (if (is-eq votes-cast u0)
      false
      (>= (/ (* votes-for u100) votes-cast) apct)
    )
  )
)

(define-private (proposal-exists (proposal-id uint))
  (is-some (map-get? proposals { proposal-id: proposal-id }))
)

(define-private (initiative-exists (iid uint))
  (is-some (map-get? initiatives { initiative-id: iid }))
)

;; ============================================================
;; MEMBERSHIP & STAKING
;; ============================================================

;; Join the DAO by staking STX
(define-public (join-dao (stake-amount uint))
  (let (
    (caller    tx-sender)
    (min-stake (var-get param-min-stake))
  )
    (asserts! (var-get dao-active) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-member caller)) ERR-ALREADY-MEMBER)
    (asserts! (>= stake-amount min-stake) ERR-INVALID-AMOUNT)

    ;; Transfer STX into the contract
    (try! (stx-transfer? stake-amount caller (as-contract tx-sender)))

    ;; Register member
    (map-set members { member: caller }
      {
        stake:               stake-amount,
        voting-power:        stake-amount,
        joined-at-block:     stacks-block-height,
        proposals-created:   u0,
        last-proposal-block: u0,
        active:              true
      }
    )

    ;; Update DAO-level counters
    (var-set total-voting-power (+ (var-get total-voting-power) stake-amount))
    (var-set member-count       (+ (var-get member-count) u1))
    (var-set dao-treasury       (+ (var-get dao-treasury) stake-amount))

    (print {
      event:  "member-joined",
      member: caller,
      stake:  stake-amount,
      block:  stacks-block-height
    })
    (ok true)
  )
)

;; Increase an existing stake to gain more voting power
(define-public (increase-stake (additional-amount uint))
  (let (
    (caller      tx-sender)
    (member-data (unwrap! (map-get? members { member: caller }) ERR-NOT-MEMBER))
  )
    (asserts! (get active member-data) ERR-NOT-MEMBER)
    (asserts! (> additional-amount u0) ERR-INVALID-AMOUNT)

    (try! (stx-transfer? additional-amount caller (as-contract tx-sender)))

    (map-set members { member: caller }
      (merge member-data {
        stake:        (+ (get stake member-data) additional-amount),
        voting-power: (+ (get voting-power member-data) additional-amount)
      })
    )

    (var-set total-voting-power (+ (var-get total-voting-power) additional-amount))
    (var-set dao-treasury       (+ (var-get dao-treasury) additional-amount))

    (print {
      event:      "stake-increased",
      member:     caller,
      additional: additional-amount,
      new-stake:  (+ (get stake member-data) additional-amount)
    })
    (ok true)
  )
)

;; Leave the DAO and reclaim full stake
(define-public (leave-dao)
  (let (
    (caller      tx-sender)
    (member-data (unwrap! (map-get? members { member: caller }) ERR-NOT-MEMBER))
    (stake       (get stake member-data))
    (vp          (get voting-power member-data))
  )
    (asserts! (get active member-data) ERR-NOT-MEMBER)

    ;; Deactivate member before transferring (re-entrancy guard)
    (map-set members { member: caller }
      (merge member-data { active: false, voting-power: u0, stake: u0 })
    )

    (var-set total-voting-power
      (if (>= (var-get total-voting-power) vp)
        (- (var-get total-voting-power) vp)
        u0
      )
    )
    (var-set member-count
      (if (>= (var-get member-count) u1)
        (- (var-get member-count) u1)
        u0
      )
    )
    (var-set dao-treasury
      (if (>= (var-get dao-treasury) stake)
        (- (var-get dao-treasury) stake)
        u0
      )
    )

    ;; Return stake to the departing member
    (try! (as-contract (stx-transfer? stake tx-sender caller)))

    (print {
      event:          "member-left",
      member:         caller,
      stake-returned: stake,
      block:          stacks-block-height
    })
    (ok true)
  )
)

;; ============================================================
;; PROPOSAL CREATION
;; ============================================================

;; Internal: write a new proposal record and bump the counter
(define-private (create-proposal-base
    (proposer       principal)
    (proposal-type  uint)
    (title          (string-ascii 64))
    (description    (string-ascii 256))
    (funding-target (optional principal))
    (funding-amount (optional uint))
    (initiative-id  (optional uint))
    (new-rank       (optional uint))
    (param-key      (optional (string-ascii 32)))
    (param-value    (optional uint))
  )
  (let (
    (pid            (+ (var-get proposal-count) u1))
    (voting-period  (var-get param-voting-period))
  )
    (map-set proposals { proposal-id: pid }
      {
        proposer:       proposer,
        proposal-type:  proposal-type,
        title:          title,
        description:    description,
        created-at:     stacks-block-height,
        vote-end-block: (+ stacks-block-height voting-period),
        execute-after:  (+ stacks-block-height voting-period EXECUTION-DELAY-BLOCKS),
        votes-for:      u0,
        votes-against:  u0,
        votes-abstain:  u0,
        executed:       false,
        passed:         false,
        cancelled:      false,
        funding-target: funding-target,
        funding-amount: funding-amount,
        initiative-id:  initiative-id,
        new-rank:       new-rank,
        param-key:      param-key,
        param-value:    param-value
      }
    )
    (var-set proposal-count pid)
    pid
  )
)

;; Guard: enforce per-member proposal cooldown and update state
(define-private (check-and-update-proposal-cooldown (caller principal))
  (let (
    (member-data (unwrap! (map-get? members { member: caller }) ERR-NOT-MEMBER))
    (last-block  (get last-proposal-block member-data))
  )
    (asserts! (get active member-data) ERR-NOT-MEMBER)
    (asserts!
      (or
        (is-eq last-block u0)
        (>= stacks-block-height (+ last-block PROPOSAL-COOLDOWN))
      )
      ERR-COOLDOWN-ACTIVE
    )
    (map-set members { member: caller }
      (merge member-data {
        proposals-created:   (+ (get proposals-created member-data) u1),
        last-proposal-block: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Propose conservation funding disbursement
(define-public (propose-funding
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (recipient   principal)
    (amount      uint)
  )
  (let (
    (caller      tx-sender)
    (treasury    (var-get dao-treasury))
    (max-funding (/ (* treasury MAX-FUNDING-PCT) u100))
  )
    (asserts! (is-member caller) ERR-NOT-MEMBER)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= amount max-funding) ERR-INVALID-AMOUNT)
    (asserts! (<= amount treasury) ERR-INSUFFICIENT-FUNDS)
    (try! (check-and-update-proposal-cooldown caller))

    (let ((pid (create-proposal-base
      caller PROPOSAL-TYPE-FUNDING title description
      (some recipient) (some amount) none none none none
    )))
      (print {
        event:         "proposal-created",
        proposal-id:   pid,
        proposal-type: "funding",
        proposer:      caller,
        recipient:     recipient,
        amount:        amount
      })
      (ok pid)
    )
  )
)

;; Propose approval/selection of a registered green initiative
(define-public (propose-initiative-approval
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (iid         uint)
  )
  (let ((caller tx-sender))
    (asserts! (is-member caller) ERR-NOT-MEMBER)
    (asserts! (initiative-exists iid) ERR-INITIATIVE-NOT-FOUND)
    (try! (check-and-update-proposal-cooldown caller))

    (let ((pid (create-proposal-base
      caller PROPOSAL-TYPE-INITIATIVE title description
      none none (some iid) none none none
    )))
      (print {
        event:         "proposal-created",
        proposal-id:   pid,
        proposal-type: "initiative",
        proposer:      caller,
        initiative-id: iid
      })
      (ok pid)
    )
  )
)

;; Propose an ecological impact rank for an initiative
(define-public (propose-eco-ranking
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (iid         uint)
    (rank        uint)
  )
  (let ((caller tx-sender))
    (asserts! (is-member caller) ERR-NOT-MEMBER)
    (asserts! (initiative-exists iid) ERR-INITIATIVE-NOT-FOUND)
    (asserts! (> rank u0) ERR-INVALID-RANK)
    (try! (check-and-update-proposal-cooldown caller))

    (let ((pid (create-proposal-base
      caller PROPOSAL-TYPE-RANKING title description
      none none (some iid) (some rank) none none
    )))
      (print {
        event:          "proposal-created",
        proposal-id:    pid,
        proposal-type:  "ranking",
        proposer:       caller,
        initiative-id:  iid,
        proposed-rank:  rank
      })
      (ok pid)
    )
  )
)

;; Propose a governance parameter update
(define-public (propose-param-update
    (title       (string-ascii 64))
    (description (string-ascii 256))
    (pkey        (string-ascii 32))
    (pval        uint)
  )
  (let ((caller tx-sender))
    (asserts! (is-member caller) ERR-NOT-MEMBER)
    ;; Only recognised parameter keys are accepted
    (asserts!
      (or (is-eq pkey "voting-period")
        (or (is-eq pkey "quorum-pct")
          (or (is-eq pkey "approval-pct")
              (is-eq pkey "min-stake")
          )
        )
      )
      ERR-INVALID-PARAMETER
    )
    (try! (check-and-update-proposal-cooldown caller))

    (let ((pid (create-proposal-base
      caller PROPOSAL-TYPE-PARAM title description
      none none none none (some pkey) (some pval)
    )))
      (print {
        event:         "proposal-created",
        proposal-id:   pid,
        proposal-type: "param-update",
        proposer:      caller,
        param-key:     pkey,
        param-value:   pval
      })
      (ok pid)
    )
  )
)

;; ============================================================
;; VOTING
;; ============================================================

(define-public (cast-vote
    (proposal-id  uint)
    (vote-choice  (string-ascii 8))
  )
  (let (
    (caller   tx-sender)
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id })
                ERR-PROPOSAL-NOT-FOUND))
    (vpower   (get-voting-power caller))
  )
    (asserts! (is-member caller) ERR-NOT-MEMBER)
    (asserts! (> vpower u0) ERR-NOT-MEMBER)
    (asserts! (not (get cancelled proposal)) ERR-VOTING-CLOSED)
    (asserts! (not (get executed proposal)) ERR-ALREADY-EXECUTED)
    (asserts! (<= stacks-block-height (get vote-end-block proposal)) ERR-VOTING-CLOSED)
    (asserts!
      (or (is-eq vote-choice "for")
        (or (is-eq vote-choice "against")
            (is-eq vote-choice "abstain")
        )
      )
      ERR-INVALID-PARAMETER
    )
    (asserts!
      (is-none (map-get? votes { proposal-id: proposal-id, voter: caller }))
      ERR-ALREADY-VOTED
    )

    ;; Record the vote
    (map-set votes { proposal-id: proposal-id, voter: caller }
      { vote: vote-choice, weight: vpower, voted-block: stacks-block-height }
    )

    ;; Tally into proposal
    (map-set proposals { proposal-id: proposal-id }
      (merge proposal {
        votes-for:     (if (is-eq vote-choice "for")
                         (+ (get votes-for proposal) vpower)
                         (get votes-for proposal)),
        votes-against: (if (is-eq vote-choice "against")
                         (+ (get votes-against proposal) vpower)
                         (get votes-against proposal)),
        votes-abstain: (if (is-eq vote-choice "abstain")
                         (+ (get votes-abstain proposal) vpower)
                         (get votes-abstain proposal))
      })
    )

    (print {
      event:       "vote-cast",
      proposal-id: proposal-id,
      voter:       caller,
      choice:      vote-choice,
      weight:      vpower,
      block:       stacks-block-height
    })
    (ok true)
  )
)

;; ============================================================
;; PROPOSAL FINALIZATION & EXECUTION
;; ============================================================

;; Finalize the voting outcome once the voting window has closed
(define-public (finalize-proposal (proposal-id uint))
  (let (
    (proposal    (unwrap! (map-get? proposals { proposal-id: proposal-id })
                   ERR-PROPOSAL-NOT-FOUND))
    (total-votes (+ (+ (get votes-for proposal) (get votes-against proposal))
                    (get votes-abstain proposal)))
  )
    (asserts! (not (get executed proposal)) ERR-ALREADY-EXECUTED)
    (asserts! (not (get cancelled proposal)) ERR-VOTING-CLOSED)
    (asserts! (> stacks-block-height (get vote-end-block proposal)) ERR-PROPOSAL-ACTIVE)

    (let (
      (quorum-met (check-quorum total-votes))
      (approved   (check-approval (get votes-for proposal) total-votes))
      (passed     (and quorum-met approved))
    )
      (map-set proposals { proposal-id: proposal-id }
        (merge proposal { passed: passed })
      )

      (print {
        event:        "proposal-finalized",
        proposal-id:  proposal-id,
        passed:       passed,
        quorum-met:   quorum-met,
        votes-for:    (get votes-for proposal),
        votes-against:(get votes-against proposal),
        votes-abstain:(get votes-abstain proposal),
        total-votes:  total-votes
      })
      (ok passed)
    )
  )
)

;; Execute a passed, timelocked proposal
(define-public (execute-proposal (proposal-id uint))
  (let (
    (caller   tx-sender)
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id })
                ERR-PROPOSAL-NOT-FOUND))
  )
    (asserts! (is-member caller) ERR-NOT-MEMBER)
    (asserts! (not (get executed proposal)) ERR-ALREADY-EXECUTED)
    (asserts! (not (get cancelled proposal)) ERR-VOTING-CLOSED)
    (asserts! (get passed proposal) ERR-PROPOSAL-REJECTED)
    (asserts! (>= stacks-block-height (get execute-after proposal)) ERR-PROPOSAL-ACTIVE)

    ;; Mark executed first (re-entrancy guard)
    (map-set proposals { proposal-id: proposal-id }
      (merge proposal { executed: true })
    )

    ;; Dispatch to the appropriate handler
    (let ((ptype (get proposal-type proposal)))
      (try!
        (if (is-eq ptype PROPOSAL-TYPE-FUNDING)
          (execute-funding-proposal proposal-id proposal)
          (if (is-eq ptype PROPOSAL-TYPE-INITIATIVE)
            (execute-initiative-proposal proposal-id proposal)
            (if (is-eq ptype PROPOSAL-TYPE-RANKING)
              (execute-ranking-proposal proposal-id proposal)
              (if (is-eq ptype PROPOSAL-TYPE-PARAM)
                (execute-param-proposal proposal-id proposal)
                ERR-INVALID-PARAMETER
              )
            )
          )
        )
      )
    )

    (print {
      event:       "proposal-executed",
      proposal-id: proposal-id,
      executor:    caller,
      block:       stacks-block-height
    })
    (ok true)
  )
)

;; Internal: disburse conservation funding
(define-private (execute-funding-proposal
    (proposal-id uint)
    (proposal {
      proposer: principal, proposal-type: uint,
      title: (string-ascii 64), description: (string-ascii 256),
      created-at: uint, vote-end-block: uint, execute-after: uint,
      votes-for: uint, votes-against: uint, votes-abstain: uint,
      executed: bool, passed: bool, cancelled: bool,
      funding-target: (optional principal), funding-amount: (optional uint),
      initiative-id: (optional uint), new-rank: (optional uint),
      param-key: (optional (string-ascii 32)), param-value: (optional uint)
    })
  )
  (let (
    (recipient (unwrap! (get funding-target proposal) ERR-INVALID-PARAMETER))
    (amount    (unwrap! (get funding-amount proposal)  ERR-INVALID-PARAMETER))
    (treasury  (var-get dao-treasury))
  )
    (asserts! (<= amount treasury) ERR-INSUFFICIENT-FUNDS)

    ;; Disburse STX to recipient
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))

    ;; Reduce treasury balance
    (var-set dao-treasury (- treasury amount))

    ;; Record the disbursement
    (let ((did (+ (var-get disbursement-count) u1)))
      (map-set funding-history { disbursement-id: did }
        {
          proposal-id:     proposal-id,
          recipient:       recipient,
          amount:          amount,
          block-disbursed: stacks-block-height
        }
      )
      (var-set disbursement-count did)
    )

    (print {
      event:              "funding-disbursed",
      proposal-id:        proposal-id,
      recipient:          recipient,
      amount:             amount,
      treasury-remaining: (var-get dao-treasury)
    })
    (ok true)
  )
)

;; Internal: approve a green initiative
(define-private (execute-initiative-proposal
    (proposal-id uint)
    (proposal {
      proposer: principal, proposal-type: uint,
      title: (string-ascii 64), description: (string-ascii 256),
      created-at: uint, vote-end-block: uint, execute-after: uint,
      votes-for: uint, votes-against: uint, votes-abstain: uint,
      executed: bool, passed: bool, cancelled: bool,
      funding-target: (optional principal), funding-amount: (optional uint),
      initiative-id: (optional uint), new-rank: (optional uint),
      param-key: (optional (string-ascii 32)), param-value: (optional uint)
    })
  )
  (let (
    (iid  (unwrap! (get initiative-id proposal) ERR-INVALID-PARAMETER))
    (init (unwrap! (map-get? initiatives { initiative-id: iid })
            ERR-INITIATIVE-NOT-FOUND))
  )
    (map-set initiatives { initiative-id: iid }
      (merge init {
        status:           STATUS-ACTIVE,
        approved-at:      stacks-block-height,
        votes-to-approve: (get votes-for proposal)
      })
    )

    (print {
      event:           "initiative-approved",
      proposal-id:     proposal-id,
      initiative-id:   iid,
      initiative-name: (get name init)
    })
    (ok true)
  )
)

;; Internal: set ecological impact ranking for an initiative
(define-private (execute-ranking-proposal
    (proposal-id uint)
    (proposal {
      proposer: principal, proposal-type: uint,
      title: (string-ascii 64), description: (string-ascii 256),
      created-at: uint, vote-end-block: uint, execute-after: uint,
      votes-for: uint, votes-against: uint, votes-abstain: uint,
      executed: bool, passed: bool, cancelled: bool,
      funding-target: (optional principal), funding-amount: (optional uint),
      initiative-id: (optional uint), new-rank: (optional uint),
      param-key: (optional (string-ascii 32)), param-value: (optional uint)
    })
  )
  (let (
    (iid  (unwrap! (get initiative-id proposal) ERR-INVALID-PARAMETER))
    (rank (unwrap! (get new-rank proposal)       ERR-INVALID-PARAMETER))
    (init (unwrap! (map-get? initiatives { initiative-id: iid })
            ERR-INITIATIVE-NOT-FOUND))
  )
    ;; Update the initiative's eco-rank field
    (map-set initiatives { initiative-id: iid }
      (merge init { eco-rank: rank })
    )
    ;; Update the leaderboard slot
    (map-set eco-rankings { rank: rank } { initiative-id: iid })

    (print {
      event:         "eco-ranking-updated",
      proposal-id:   proposal-id,
      initiative-id: iid,
      new-rank:      rank
    })
    (ok true)
  )
)

;; Internal: apply a governance parameter change
(define-private (execute-param-proposal
    (proposal-id uint)
    (proposal {
      proposer: principal, proposal-type: uint,
      title: (string-ascii 64), description: (string-ascii 256),
      created-at: uint, vote-end-block: uint, execute-after: uint,
      votes-for: uint, votes-against: uint, votes-abstain: uint,
      executed: bool, passed: bool, cancelled: bool,
      funding-target: (optional principal), funding-amount: (optional uint),
      initiative-id: (optional uint), new-rank: (optional uint),
      param-key: (optional (string-ascii 32)), param-value: (optional uint)
    })
  )
  (let (
    (pkey (unwrap! (get param-key   proposal) ERR-INVALID-PARAMETER))
    (pval (unwrap! (get param-value proposal) ERR-INVALID-PARAMETER))
  )
    (try! (if (is-eq pkey "voting-period")
      (begin
        (asserts! (>= pval u144) ERR-INVALID-PARAMETER)
        (var-set param-voting-period pval)
        (ok true)
      )
      (if (is-eq pkey "quorum-pct")
        (begin
          (asserts! (and (>= pval u1) (<= pval u100)) ERR-INVALID-PARAMETER)
          (var-set param-quorum-pct pval)
          (ok true)
        )
        (if (is-eq pkey "approval-pct")
          (begin
            (asserts! (and (>= pval u1) (<= pval u100)) ERR-INVALID-PARAMETER)
            (var-set param-approval-pct pval)
            (ok true)
          )
          (if (is-eq pkey "min-stake")
            (begin
              (asserts! (> pval u0) ERR-INVALID-PARAMETER)
              (var-set param-min-stake pval)
              (ok true)
            )
            ERR-INVALID-PARAMETER
          )
        )
      )
    ))

    (print {
      event:       "param-updated",
      proposal-id: proposal-id,
      param-key:   pkey,
      new-value:   pval
    })
    (ok true)
  )
)

;; ============================================================
;; GREEN INITIATIVE MANAGEMENT
;; ============================================================

;; Any member can nominate a new green initiative for DAO review
(define-public (register-initiative
    (name         (string-ascii 64))
    (description  (string-ascii 256))
    (funding-goal uint)
  )
  (let (
    (caller tx-sender)
    (iid    (+ (var-get initiative-count) u1))
  )
    (asserts! (is-member caller) ERR-NOT-MEMBER)
    (asserts! (< (var-get initiative-count) MAX-INITIATIVES) ERR-INVALID-PARAMETER)
    (asserts! (> funding-goal u0) ERR-INVALID-AMOUNT)

    (map-set initiatives { initiative-id: iid }
      {
        name:             name,
        description:      description,
        lead:             caller,
        status:           STATUS-PENDING,
        eco-rank:         u0,
        funding-goal:     funding-goal,
        funding-received: u0,
        added-at:         stacks-block-height,
        approved-at:      u0,
        votes-to-approve: u0
      }
    )
    (var-set initiative-count iid)

    (print {
      event:        "initiative-registered",
      initiative-id: iid,
      name:          name,
      lead:          caller,
      funding-goal:  funding-goal
    })
    (ok iid)
  )
)

;; Initiative lead marks their initiative as completed
(define-public (complete-initiative (iid uint))
  (let (
    (caller tx-sender)
    (init   (unwrap! (map-get? initiatives { initiative-id: iid })
               ERR-INITIATIVE-NOT-FOUND))
  )
    (asserts! (is-eq caller (get lead init)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status init) STATUS-ACTIVE) ERR-INVALID-PARAMETER)

    (map-set initiatives { initiative-id: iid }
      (merge init { status: STATUS-COMPLETED })
    )

    (print {
      event:         "initiative-completed",
      initiative-id: iid,
      name:          (get name init),
      lead:          caller
    })
    (ok true)
  )
)

;; Anyone (member or not) can donate STX directly to an active initiative
(define-public (donate-to-initiative (iid uint) (amount uint))
  (let (
    (caller tx-sender)
    (init   (unwrap! (map-get? initiatives { initiative-id: iid })
               ERR-INITIATIVE-NOT-FOUND))
  )
    (asserts! (is-eq (get status init) STATUS-ACTIVE) ERR-INVALID-PARAMETER)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)

    (try! (stx-transfer? amount caller (as-contract tx-sender)))

    (map-set initiatives { initiative-id: iid }
      (merge init { funding-received: (+ (get funding-received init) amount) })
    )
    (var-set dao-treasury (+ (var-get dao-treasury) amount))

    (print {
      event:         "initiative-donation",
      initiative-id: iid,
      donor:         caller,
      amount:        amount
    })
    (ok true)
  )
)

;; ============================================================
;; ADMIN / EMERGENCY FUNCTIONS
;; ============================================================

;; Cancel a proposal before voting closes (proposer or contract owner only)
(define-public (cancel-proposal (proposal-id uint))
  (let (
    (caller   tx-sender)
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id })
                ERR-PROPOSAL-NOT-FOUND))
  )
    (asserts!
      (or (is-eq caller (get proposer proposal))
          (is-eq caller CONTRACT-OWNER))
      ERR-NOT-AUTHORIZED
    )
    (asserts! (not (get executed proposal)) ERR-ALREADY-EXECUTED)
    (asserts! (not (get cancelled proposal)) ERR-VOTING-CLOSED)
    (asserts! (<= stacks-block-height (get vote-end-block proposal)) ERR-VOTING-CLOSED)

    (map-set proposals { proposal-id: proposal-id }
      (merge proposal { cancelled: true })
    )

    (print {
      event:        "proposal-cancelled",
      proposal-id:  proposal-id,
      cancelled-by: caller
    })
    (ok true)
  )
)

;; Emergency pause / unpause (contract owner only)
(define-public (set-dao-active (active bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set dao-active active)
    (print { event: "dao-active-changed", active: active })
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-member-info (who principal))
  (map-get? members { member: who })
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-initiative (iid uint))
  (map-get? initiatives { initiative-id: iid })
)

(define-read-only (get-eco-ranking (rank uint))
  (map-get? eco-rankings { rank: rank })
)

(define-read-only (get-disbursement (did uint))
  (map-get? funding-history { disbursement-id: did })
)

(define-read-only (get-dao-stats)
  {
    treasury:           (var-get dao-treasury),
    total-voting-power: (var-get total-voting-power),
    member-count:       (var-get member-count),
    proposal-count:     (var-get proposal-count),
    initiative-count:   (var-get initiative-count),
    disbursement-count: (var-get disbursement-count),
    dao-active:         (var-get dao-active)
  }
)

(define-read-only (get-governance-params)
  {
    voting-period: (var-get param-voting-period),
    quorum-pct:    (var-get param-quorum-pct),
    approval-pct:  (var-get param-approval-pct),
    min-stake:     (var-get param-min-stake)
  }
)

;; Returns a live status snapshot for a proposal
(define-read-only (get-proposal-status (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal
    (let (
      (now         stacks-block-height)
      (total-votes (+ (+ (get votes-for proposal) (get votes-against proposal))
                      (get votes-abstain proposal)))
    )
      (ok {
        voting-open:       (<= now (get vote-end-block proposal)),
        can-execute:       (and
                             (get passed proposal)
                             (not (get executed proposal))
                             (>= now (get execute-after proposal))
                           ),
        quorum-met:        (check-quorum total-votes),
        currently-passing: (check-approval (get votes-for proposal) total-votes),
        total-votes:       total-votes,
        blocks-remaining:  (if (<= now (get vote-end-block proposal))
                             (- (get vote-end-block proposal) now)
                             u0
                           )
      })
    )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; Returns whether a given principal is eligible to vote on a proposal
(define-read-only (can-member-vote (proposal-id uint) (who principal))
  (and
    (is-member who)
    (> (get-voting-power who) u0)
    (is-none (map-get? votes { proposal-id: proposal-id, voter: who }))
    (match (map-get? proposals { proposal-id: proposal-id })
      proposal (and
        (not (get cancelled proposal))
        (not (get executed proposal))
        (<= stacks-block-height (get vote-end-block proposal))
      )
      false
    )
  )
)
