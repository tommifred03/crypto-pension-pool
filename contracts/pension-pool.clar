;; Crypto-Powered Pension Token Pool
;; A decentralized pension savings protocol for long-term collective savings with yield rewards

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-balance (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-vesting-not-complete (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-not-found (err u105))
(define-constant err-pool-paused (err u106))
(define-constant err-invalid-parameter (err u107))
(define-constant err-zero-amount (err u108))
(define-constant err-self-transfer (err u109))
(define-constant err-calculation-error (err u110))

;; Minimum and maximum values
(define-constant min-deposit u1000000) ;; 1 STX minimum
(define-constant max-yield-rate u10000) ;; 100% max (basis points)
(define-constant min-vesting-blocks u144) ;; ~1 day minimum
(define-constant max-vesting-blocks u52560000) ;; ~100 years maximum
(define-constant basis-points u10000)

;; Data Variables
(define-data-var total-pool-balance uint u0)
(define-data-var total-participants uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var yield-rate-basis-points uint u500) ;; 5% annual default
(define-data-var vesting-period-blocks uint u52560) ;; ~1 year default
(define-data-var pool-active bool true)
(define-data-var emergency-pause bool false)
(define-data-var pool-creation-height uint u0)

;; Data Maps
(define-map participant-accounts
  { participant: principal }
  {
    total-deposited: uint,
    total-withdrawn: uint,
    current-balance: uint,
    deposit-height: uint,
    vesting-complete-height: uint,
    last-claim-height: uint,
    rewards-earned: uint,
    active: bool
  }
)

(define-map deposit-history
  { participant: principal, deposit-id: uint }
  {
    amount: uint,
    timestamp-height: uint,
    vesting-end-height: uint,
    withdrawn: bool
  }
)

(define-map participant-deposit-count
  { participant: principal }
  { count: uint }
)

(define-map yield-snapshots
  { height: uint }
  {
    total-pool: uint,
    yield-rate: uint,
    participants: uint
  }
)

;; Private Functions

(define-private (calculate-yield-reward (balance uint) (blocks-elapsed uint) (rate uint))
  (let
    (
      (annual-blocks u52560) ;; Approximate blocks per year
      (rate-decimal (/ rate basis-points))
      (time-fraction (/ (* blocks-elapsed basis-points) annual-blocks))
      (reward (/ (* (* balance rate) time-fraction) (* basis-points basis-points)))
    )
    (ok reward)
  )
)

(define-private (is-vesting-complete (participant principal))
  (match (map-get? participant-accounts { participant: participant })
    account
      (let
        (
          (vesting-end (get vesting-complete-height account))
        )
        (>= stacks-block-height vesting-end)
      )
    false
  )
)

(define-private (get-blocks-since-deposit (participant principal))
  (let
    (
      (account (unwrap! (map-get? participant-accounts { participant: participant }) u0))
      (deposit-height (get deposit-height account))
    )
    (if (> stacks-block-height deposit-height)
        (- stacks-block-height deposit-height)
        u0
    )
  )
)

(define-private (update-pool-balance (amount uint) (add bool))
  (begin
    (if add
        (var-set total-pool-balance (+ (var-get total-pool-balance) amount))
        (if (>= (var-get total-pool-balance) amount)
            (var-set total-pool-balance (- (var-get total-pool-balance) amount))
            (var-set total-pool-balance u0)
        )
    )
    true
  )
)

(define-private (record-yield-snapshot)
  (begin
    (map-set yield-snapshots
      { height: stacks-block-height }
      {
        total-pool: (var-get total-pool-balance),
        yield-rate: (var-get yield-rate-basis-points),
        participants: (var-get total-participants)
      }
    )
    true
  )
)

(define-private (validate-amount (amount uint))
  (and (> amount u0) (>= amount min-deposit))
)

(define-private (calculate-current-rewards (participant principal))
  (let
    (
      (account (unwrap! (map-get? participant-accounts { participant: participant }) (ok u0)))
      (balance (get current-balance account))
      (last-claim (get last-claim-height account))
      (blocks-elapsed (if (> stacks-block-height last-claim) (- stacks-block-height last-claim) u0))
      (current-rate (var-get yield-rate-basis-points))
    )
    (if (> blocks-elapsed u0)
        (calculate-yield-reward balance blocks-elapsed current-rate)
        (ok u0)
    )
  )
)

;; Public Functions

(define-public (deposit (amount uint))
  (let
    (
      (participant tx-sender)
      (current-height stacks-block-height)
      (vesting-blocks (var-get vesting-period-blocks))
      (vesting-end (+ current-height vesting-blocks))
      (existing-account (map-get? participant-accounts { participant: participant }))
    )
    (asserts! (var-get pool-active) err-pool-paused)
    (asserts! (not (var-get emergency-pause)) err-pool-paused)
    (asserts! (validate-amount amount) err-invalid-amount)
    
    (if (is-some existing-account)
        (let
          (
            (account (unwrap! existing-account err-not-found))
            (new-balance (+ (get current-balance account) amount))
            (new-total-deposited (+ (get total-deposited account) amount))
          )
          (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
          (map-set participant-accounts
            { participant: participant }
            {
              total-deposited: new-total-deposited,
              total-withdrawn: (get total-withdrawn account),
              current-balance: new-balance,
              deposit-height: current-height,
              vesting-complete-height: vesting-end,
              last-claim-height: current-height,
              rewards-earned: (get rewards-earned account),
              active: true
            }
          )
          (update-pool-balance amount true)
          (record-yield-snapshot)
          (ok true)
        )
        (begin
          (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
          (map-set participant-accounts
            { participant: participant }
            {
              total-deposited: amount,
              total-withdrawn: u0,
              current-balance: amount,
              deposit-height: current-height,
              vesting-complete-height: vesting-end,
              last-claim-height: current-height,
              rewards-earned: u0,
              active: true
            }
          )
          (var-set total-participants (+ (var-get total-participants) u1))
          (update-pool-balance amount true)
          (record-yield-snapshot)
          (ok true)
        )
    )
  )
)

(define-public (claim-rewards)
  (let
    (
      (participant tx-sender)
      (account (unwrap! (map-get? participant-accounts { participant: participant }) err-not-found))
      (rewards (unwrap! (calculate-current-rewards participant) err-calculation-error))
    )
    (asserts! (> rewards u0) err-zero-amount)
    (asserts! (get active account) err-not-found)
    
    (try! (as-contract (stx-transfer? rewards tx-sender participant)))
    
    (map-set participant-accounts
      { participant: participant }
      (merge account {
        last-claim-height: stacks-block-height,
        rewards-earned: (+ (get rewards-earned account) rewards)
      })
    )
    
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) rewards))
    (ok rewards)
  )
)

(define-public (withdraw (amount uint))
  (let
    (
      (participant tx-sender)
      (account (unwrap! (map-get? participant-accounts { participant: participant }) err-not-found))
      (current-balance (get current-balance account))
    )
    (asserts! (get active account) err-not-found)
    (asserts! (> amount u0) err-zero-amount)
    (asserts! (<= amount current-balance) err-insufficient-balance)
    (asserts! (is-vesting-complete participant) err-vesting-not-complete)
    
    (try! (as-contract (stx-transfer? amount tx-sender participant)))
    
    (map-set participant-accounts
      { participant: participant }
      (merge account {
        current-balance: (- current-balance amount),
        total-withdrawn: (+ (get total-withdrawn account) amount),
        active: (if (is-eq (- current-balance amount) u0) false true)
      })
    )
    
    (update-pool-balance amount false)
    (ok amount)
  )
)

(define-public (withdraw-all)
  (let
    (
      (participant tx-sender)
      (account (unwrap! (map-get? participant-accounts { participant: participant }) err-not-found))
      (balance (get current-balance account))
    )
    (withdraw balance)
  )
)

;; Admin Functions

(define-public (set-yield-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-rate max-yield-rate) err-invalid-parameter)
    (var-set yield-rate-basis-points new-rate)
    (ok true)
  )
)

(define-public (set-vesting-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= new-period min-vesting-blocks) err-invalid-parameter)
    (asserts! (<= new-period max-vesting-blocks) err-invalid-parameter)
    (var-set vesting-period-blocks new-period)
    (ok true)
  )
)

(define-public (toggle-pool-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set pool-active (not (var-get pool-active)))
    (ok (var-get pool-active))
  )
)

(define-public (emergency-pause-toggle)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set emergency-pause (not (var-get emergency-pause)))
    (ok (var-get emergency-pause))
  )
)

;; Read-only Functions

(define-read-only (get-participant-account (participant principal))
  (map-get? participant-accounts { participant: participant })
)

(define-read-only (get-participant-balance (participant principal))
  (match (map-get? participant-accounts { participant: participant })
    account (ok (get current-balance account))
    err-not-found
  )
)

(define-read-only (get-total-pool-balance)
  (ok (var-get total-pool-balance))
)

(define-read-only (get-total-participants)
  (ok (var-get total-participants))
)

(define-read-only (get-yield-rate)
  (ok (var-get yield-rate-basis-points))
)

(define-read-only (get-vesting-period)
  (ok (var-get vesting-period-blocks))
)

(define-read-only (get-pool-status)
  (ok (var-get pool-active))
)

(define-read-only (get-emergency-pause-status)
  (ok (var-get emergency-pause))
)

(define-read-only (check-vesting-status (participant principal))
  (let
    (
      (account (unwrap! (map-get? participant-accounts { participant: participant }) err-not-found))
      (vesting-end (get vesting-complete-height account))
    )
    (ok {
      is-complete: (>= stacks-block-height vesting-end),
      blocks-remaining: (if (> vesting-end stacks-block-height) (- vesting-end stacks-block-height) u0),
      vesting-end-height: vesting-end
    })
  )
)

(define-read-only (get-pending-rewards (participant principal))
  (calculate-current-rewards participant)
)

(define-read-only (get-pool-statistics)
  (ok {
    total-balance: (var-get total-pool-balance),
    total-participants: (var-get total-participants),
    total-rewards: (var-get total-rewards-distributed),
    yield-rate: (var-get yield-rate-basis-points),
    vesting-period: (var-get vesting-period-blocks),
    pool-active: (var-get pool-active),
    emergency-pause: (var-get emergency-pause)
  })
)

(define-read-only (get-yield-snapshot (height uint))
  (map-get? yield-snapshots { height: height })
)

(define-read-only (estimate-future-rewards (participant principal) (future-blocks uint))
  (let
    (
      (account (unwrap! (map-get? participant-accounts { participant: participant }) err-not-found))
      (balance (get current-balance account))
      (current-rate (var-get yield-rate-basis-points))
    )
    (calculate-yield-reward balance future-blocks current-rate)
  )
)

;; Contract initialization
(begin
  (var-set pool-creation-height stacks-block-height)
)

