;; Tiered Payment Calculation Contract
;; Based on data influence scores without block height dependency

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-score (err u103))
(define-constant err-invalid-tier (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-epoch-not-active (err u106))
(define-constant err-already-claimed (err u107))

;; Data Variables
(define-data-var current-epoch uint u0)
(define-data-var epoch-active bool false)
(define-data-var total-pool uint u0)

;; Payment tier thresholds and multipliers
;; Tier 1: 0-100 score = 1x multiplier
;; Tier 2: 101-500 score = 2x multiplier
;; Tier 3: 501-1000 score = 3x multiplier
;; Tier 4: 1001-5000 score = 5x multiplier
;; Tier 5: 5001+ score = 10x multiplier

(define-map tier-config
  uint
  {
    min-score: uint,
    max-score: uint,
    multiplier: uint
  }
)

;; User influence scores per epoch
(define-map user-scores
  {user: principal, epoch: uint}
  {
    score: uint,
    tier: uint,
    claimed: bool
  }
)

;; Epoch statistics
(define-map epoch-stats
  uint
  {
    total-score: uint,
    total-users: uint,
    reward-pool: uint,
    distributed: uint
  }
)

;; Initialize tier configuration
(map-set tier-config u1 {min-score: u0, max-score: u100, multiplier: u1})
(map-set tier-config u2 {min-score: u101, max-score: u500, multiplier: u2})
(map-set tier-config u3 {min-score: u501, max-score: u1000, multiplier: u3})
(map-set tier-config u4 {min-score: u1001, max-score: u5000, multiplier: u5})
(map-set tier-config u5 {min-score: u5001, max-score: u999999999, multiplier: u10})

;; Read-only functions

(define-read-only (get-current-epoch)
  (ok (var-get current-epoch))
)

(define-read-only (is-epoch-active)
  (ok (var-get epoch-active))
)

(define-read-only (get-tier-config (tier uint))
  (ok (map-get? tier-config tier))
)

(define-read-only (get-user-score (user principal) (epoch uint))
  (ok (map-get? user-scores {user: user, epoch: epoch}))
)

(define-read-only (get-epoch-stats (epoch uint))
  (ok (map-get? epoch-stats epoch))
)

(define-read-only (calculate-tier (score uint))
  (if (<= score u100)
    (ok u1)
    (if (<= score u500)
      (ok u2)
      (if (<= score u1000)
        (ok u3)
        (if (<= score u5000)
          (ok u4)
          (ok u5)
        )
      )
    )
  )
)

(define-read-only (calculate-payment (user principal) (epoch uint))
  (let
    (
      (user-data (unwrap! (map-get? user-scores {user: user, epoch: epoch}) err-not-found))
      (epoch-data (unwrap! (map-get? epoch-stats epoch) err-not-found))
      (tier-data (unwrap! (map-get? tier-config (get tier user-data)) err-invalid-tier))
      (weighted-score (* (get score user-data) (get multiplier tier-data)))
      (total-weighted (get total-score epoch-data))
      (pool (get reward-pool epoch-data))
    )
    (if (is-eq total-weighted u0)
      (ok u0)
      (ok (/ (* weighted-score pool) total-weighted))
    )
  )
)

;; Public functions

(define-public (start-new-epoch (reward-pool uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (var-get epoch-active) false) err-epoch-not-active)
    
    (let
      (
        (new-epoch (+ (var-get current-epoch) u1))
      )
      (var-set current-epoch new-epoch)
      (var-set epoch-active true)
      (var-set total-pool reward-pool)
      
      (map-set epoch-stats new-epoch {
        total-score: u0,
        total-users: u0,
        reward-pool: reward-pool,
        distributed: u0
      })
      
      (ok new-epoch)
    )
  )
)

(define-public (submit-score (user principal) (score uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (var-get epoch-active) err-epoch-not-active)
    (asserts! (> score u0) err-invalid-score)
    
    (let
      (
        (epoch (var-get current-epoch))
        (tier (unwrap! (calculate-tier score) err-invalid-tier))
        (tier-data (unwrap! (map-get? tier-config tier) err-invalid-tier))
        (weighted-score (* score (get multiplier tier-data)))
        (existing-data (map-get? user-scores {user: user, epoch: epoch}))
        (epoch-data (unwrap! (map-get? epoch-stats epoch) err-not-found))
      )
      
      ;; Update or insert user score
      (map-set user-scores
        {user: user, epoch: epoch}
        {
          score: score,
          tier: tier,
          claimed: false
        }
      )
      
      ;; Update epoch statistics
      (if (is-none existing-data)
        ;; New user for this epoch
        (map-set epoch-stats epoch {
          total-score: (+ (get total-score epoch-data) weighted-score),
          total-users: (+ (get total-users epoch-data) u1),
          reward-pool: (get reward-pool epoch-data),
          distributed: (get distributed epoch-data)
        })
        ;; Existing user - update score
        (let
          (
            (old-data (unwrap-panic existing-data))
            (old-tier-data (unwrap-panic (map-get? tier-config (get tier old-data))))
            (old-weighted (* (get score old-data) (get multiplier old-tier-data)))
          )
          (map-set epoch-stats epoch {
            total-score: (+ (- (get total-score epoch-data) old-weighted) weighted-score),
            total-users: (get total-users epoch-data),
            reward-pool: (get reward-pool epoch-data),
            distributed: (get distributed epoch-data)
          })
        )
      )
      
      (ok {tier: tier, weighted-score: weighted-score})
    )
  )
)

(define-public (claim-payment (epoch uint))
  (let
    (
      (user-data (unwrap! (map-get? user-scores {user: tx-sender, epoch: epoch}) err-not-found))
      (payment (unwrap! (calculate-payment tx-sender epoch) err-not-found))
      (epoch-data (unwrap! (map-get? epoch-stats epoch) err-not-found))
    )
    
    (asserts! (not (get claimed user-data)) err-already-claimed)
    (asserts! (>= (var-get total-pool) payment) err-insufficient-funds)
    
    ;; Mark as claimed
    (map-set user-scores
      {user: tx-sender, epoch: epoch}
      (merge user-data {claimed: true})
    )
    
    ;; Update epoch distributed amount
    (map-set epoch-stats epoch
      (merge epoch-data {distributed: (+ (get distributed epoch-data) payment)})
    )
    
    ;; Deduct from total pool
    (var-set total-pool (- (var-get total-pool) payment))
    
    (ok payment)
  )
)

(define-public (end-epoch)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (var-get epoch-active) err-epoch-not-active)
    
    (var-set epoch-active false)
    (ok (var-get current-epoch))
  )
)

(define-public (update-tier-config (tier uint) (min-score uint) (max-score uint) (multiplier uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= tier u1) (<= tier u5)) err-invalid-tier)
    
    (ok (map-set tier-config tier {
      min-score: min-score,
      max-score: max-score,
      multiplier: multiplier
    }))
  )
)

;; Batch submit scores (for efficiency)
(define-public (batch-submit-scores (users (list 50 principal)) (scores (list 50 uint)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map submit-score-helper users scores))
  )
)

(define-private (submit-score-helper (user principal) (score uint))
  (match (submit-score user score)
    success true
    error false
  )
)