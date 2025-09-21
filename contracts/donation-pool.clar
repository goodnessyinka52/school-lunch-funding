;; School Lunch Funding - Donation Pool Contract
;; Collect and manage community donations for meal programs

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-CAMPAIGN-NOT-FOUND (err u101))
(define-constant ERR-CAMPAIGN-ENDED (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-CAMPAIGN-NOT-ENDED (err u104))
(define-constant ERR-FUNDS-ALREADY-DISTRIBUTED (err u105))
(define-constant ERR-INSUFFICIENT-FUNDS (err u106))
(define-constant MIN-DONATION u1000000) ;; 1 STX minimum
(define-constant MAX-CAMPAIGNS u100)
(define-constant CAMPAIGN-DURATION u14400) ;; ~100 days in blocks

;; Data Variables
(define-data-var campaign-counter uint u0)
(define-data-var total-donations uint u0)
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var platform-fee-rate uint u2) ;; 2% platform fee

;; Data Maps
(define-map funding-campaigns
  { campaign-id: uint }
  {
    school-name: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    amount-raised: uint,
    start-height: uint,
    end-height: uint,
    campaign-admin: principal,
    status: (string-ascii 20),
    beneficiary-address: principal,
    funds-distributed: bool,
    donor-count: uint
  }
)

(define-map campaign-donations
  { campaign-id: uint, donor: principal }
  {
    amount: uint,
    donation-date: uint,
    anonymous: bool,
    message: (optional (string-ascii 200))
  }
)

(define-map donor-profiles
  { donor: principal }
  {
    total-donated: uint,
    campaigns-supported: uint,
    first-donation: uint,
    last-donation: uint,
    preferred-anonymous: bool
  }
)

(define-map campaign-updates
  { campaign-id: uint, update-id: uint }
  {
    update-date: uint,
    title: (string-ascii 100),
    content: (string-ascii 500),
    author: principal
  }
)

(define-map milestone-rewards
  { campaign-id: uint, milestone-percentage: uint }
  {
    target-amount: uint,
    reward-description: (string-ascii 200),
    achieved: bool,
    achievement-date: (optional uint)
  }
)

(define-map recurring-donations
  { donor: principal, campaign-id: uint }
  {
    amount: uint,
    frequency: uint, ;; blocks between donations
    last-donation: uint,
    total-recurring-amount: uint,
    active: bool
  }
)

;; Private Functions

(define-private (get-next-campaign-id)
  (let (
    (current-id (var-get campaign-counter))
  )
    (var-set campaign-counter (+ current-id u1))
    current-id
  )
)

(define-private (is-campaign-active (campaign-id uint))
  (match (map-get? funding-campaigns { campaign-id: campaign-id })
    campaign (and 
      (is-eq (get status campaign) "active")
      (<= block-height (get end-height campaign))
    )
    false
  )
)

(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-rate)) u100)
)

(define-private (update-donor-profile (donor principal) (amount uint))
  (let (
    (current-profile (default-to
      { total-donated: u0, campaigns-supported: u0, first-donation: u0, last-donation: u0, preferred-anonymous: false }
      (map-get? donor-profiles { donor: donor })
    ))
    (is-first-donation (is-eq (get total-donated current-profile) u0))
  )
    (map-set donor-profiles
      { donor: donor }
      (merge current-profile {
        total-donated: (+ (get total-donated current-profile) amount),
        campaigns-supported: (+ (get campaigns-supported current-profile) u1),
        first-donation: (if is-first-donation block-height (get first-donation current-profile)),
        last-donation: block-height
      })
    )
  )
)

(define-private (check-milestones (campaign-id uint) (new-amount uint))
  ;; Check if donation triggers milestone achievements
  (let (
    (campaign (unwrap! (map-get? funding-campaigns { campaign-id: campaign-id }) false))
    (goal (get funding-goal campaign))
    (percentage-reached (/ (* new-amount u100) goal))
  )
    ;; This is a simplified milestone check - in full implementation would check all milestones
    (if (>= percentage-reached u25)
      (map-set milestone-rewards
        { campaign-id: campaign-id, milestone-percentage: u25 }
        {
          target-amount: (/ goal u4),
          reward-description: "25% funding milestone reached!",
          achieved: true,
          achievement-date: (some block-height)
        }
      )
      true
    )
  )
)

;; Public Functions

(define-public (create-campaign
    (school-name (string-ascii 100))
    (description (string-ascii 500))
    (funding-goal uint)
    (campaign-duration uint)
    (beneficiary-address principal)
  )
  (let (
    (campaign-id (get-next-campaign-id))
    (end-height (+ block-height campaign-duration))
  )
    (asserts! (< campaign-id MAX-CAMPAIGNS) (err u107))
    (asserts! (> funding-goal u0) ERR-INVALID-AMOUNT)
    (asserts! (> campaign-duration u0) (err u108))
    
    ;; Create the campaign
    (map-set funding-campaigns
      { campaign-id: campaign-id }
      {
        school-name: school-name,
        description: description,
        funding-goal: funding-goal,
        amount-raised: u0,
        start-height: block-height,
        end-height: end-height,
        campaign-admin: tx-sender,
        status: "active",
        beneficiary-address: beneficiary-address,
        funds-distributed: false,
        donor-count: u0
      }
    )
    
    (ok campaign-id)
  )
)

(define-public (donate-to-campaign
    (campaign-id uint)
    (amount uint)
    (anonymous bool)
    (message (optional (string-ascii 200)))
  )
  (let (
    (donor tx-sender)
    (campaign (unwrap! (map-get? funding-campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
  )
    (asserts! (>= amount MIN-DONATION) ERR-INVALID-AMOUNT)
    (asserts! (is-campaign-active campaign-id) ERR-CAMPAIGN-ENDED)
    
    ;; Transfer donation amount to contract
    (try! (stx-transfer? amount donor (as-contract tx-sender)))
    
    ;; Record the donation
    (map-set campaign-donations
      { campaign-id: campaign-id, donor: donor }
      {
        amount: amount,
        donation-date: block-height,
        anonymous: anonymous,
        message: message
      }
    )
    
    ;; Update campaign totals
    (map-set funding-campaigns
      { campaign-id: campaign-id }
      (merge campaign {
        amount-raised: (+ (get amount-raised campaign) amount),
        donor-count: (+ (get donor-count campaign) u1)
      })
    )
    
    ;; Update donor profile
    (update-donor-profile donor amount)
    
    ;; Update total donations counter
    (var-set total-donations (+ (var-get total-donations) amount))
    
    ;; Check milestones
    (check-milestones campaign-id (+ (get amount-raised campaign) amount))
    
    (ok amount)
  )
)

(define-public (distribute-funds (campaign-id uint))
  (let (
    (campaign (unwrap! (map-get? funding-campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
    (total-raised (get amount-raised campaign))
    (platform-fee (calculate-platform-fee total-raised))
    (distribution-amount (- total-raised platform-fee))
  )
    (asserts! (or 
      (is-eq tx-sender (get campaign-admin campaign))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR-UNAUTHORIZED)
    (asserts! (> block-height (get end-height campaign)) ERR-CAMPAIGN-NOT-ENDED)
    (asserts! (not (get funds-distributed campaign)) ERR-FUNDS-ALREADY-DISTRIBUTED)
    (asserts! (> total-raised u0) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer funds to beneficiary
    (try! (as-contract (stx-transfer? distribution-amount tx-sender (get beneficiary-address campaign))))
    
    ;; Transfer platform fee to admin if any
    (if (> platform-fee u0)
      (try! (as-contract (stx-transfer? platform-fee tx-sender (var-get contract-admin))))
      true
    )
    
    ;; Mark campaign as distributed
    (map-set funding-campaigns
      { campaign-id: campaign-id }
      (merge campaign {
        status: "completed",
        funds-distributed: true
      })
    )
    
    (ok distribution-amount)
  )
)

(define-public (setup-recurring-donation
    (campaign-id uint)
    (amount uint)
    (frequency uint)
  )
  (let (
    (donor tx-sender)
  )
    (asserts! (>= amount MIN-DONATION) ERR-INVALID-AMOUNT)
    (asserts! (> frequency u0) (err u109))
    (asserts! (is-some (map-get? funding-campaigns { campaign-id: campaign-id })) ERR-CAMPAIGN-NOT-FOUND)
    
    ;; Set up recurring donation
    (map-set recurring-donations
      { donor: donor, campaign-id: campaign-id }
      {
        amount: amount,
        frequency: frequency,
        last-donation: block-height,
        total-recurring-amount: u0,
        active: true
      }
    )
    
    ;; Make initial donation
    (donate-to-campaign campaign-id amount false none)
  )
)

(define-public (process-recurring-donation (donor principal) (campaign-id uint))
  (let (
    (recurring (unwrap! (map-get? recurring-donations { donor: donor, campaign-id: campaign-id }) (err u110)))
    (amount (get amount recurring))
    (frequency (get frequency recurring))
    (last-donation (get last-donation recurring))
  )
    (asserts! (get active recurring) (err u111))
    (asserts! (>= (- block-height last-donation) frequency) (err u112))
    (asserts! (is-campaign-active campaign-id) ERR-CAMPAIGN-ENDED)
    
    ;; Process recurring donation (would need donor's pre-approval in real implementation)
    (try! (donate-to-campaign campaign-id amount false none))
    
    ;; Update recurring donation record
    (map-set recurring-donations
      { donor: donor, campaign-id: campaign-id }
      (merge recurring {
        last-donation: block-height,
        total-recurring-amount: (+ (get total-recurring-amount recurring) amount)
      })
    )
    
    (ok amount)
  )
)

(define-public (cancel-recurring-donation (campaign-id uint))
  (let (
    (donor tx-sender)
    (recurring (unwrap! (map-get? recurring-donations { donor: donor, campaign-id: campaign-id }) (err u110)))
  )
    (ok (map-set recurring-donations
      { donor: donor, campaign-id: campaign-id }
      (merge recurring {
        active: false
      })
    ))
  )
)

(define-public (add-campaign-update
    (campaign-id uint)
    (update-id uint)
    (title (string-ascii 100))
    (content (string-ascii 500))
  )
  (let (
    (campaign (unwrap! (map-get? funding-campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get campaign-admin campaign)) ERR-UNAUTHORIZED)
    
    (ok (map-set campaign-updates
      { campaign-id: campaign-id, update-id: update-id }
      {
        update-date: block-height,
        title: title,
        content: content,
        author: tx-sender
      }
    ))
  )
)

(define-public (emergency-pause-campaign (campaign-id uint))
  (let (
    (campaign (unwrap! (map-get? funding-campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    (ok (map-set funding-campaigns
      { campaign-id: campaign-id }
      (merge campaign {
        status: "paused"
      })
    ))
  )
)

;; Read-only functions

(define-read-only (get-campaign (campaign-id uint))
  (map-get? funding-campaigns { campaign-id: campaign-id })
)

(define-read-only (get-donation (campaign-id uint) (donor principal))
  (map-get? campaign-donations { campaign-id: campaign-id, donor: donor })
)

(define-read-only (get-donor-profile (donor principal))
  (map-get? donor-profiles { donor: donor })
)

(define-read-only (get-campaign-update (campaign-id uint) (update-id uint))
  (map-get? campaign-updates { campaign-id: campaign-id, update-id: update-id })
)

(define-read-only (get-recurring-donation (donor principal) (campaign-id uint))
  (map-get? recurring-donations { donor: donor, campaign-id: campaign-id })
)

(define-read-only (get-total-donations)
  (var-get total-donations)
)

(define-read-only (get-total-campaigns)
  (var-get campaign-counter)
)

(define-read-only (is-campaign-active-check (campaign-id uint))
  (is-campaign-active campaign-id)
)
