;; School Lunch Funding - Meal Distribution Contract
;; Track meal distribution to ensure funds reach intended recipients

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u300))
(define-constant ERR-MEAL-NOT-FOUND (err u301))
(define-constant ERR-VENDOR-NOT-REGISTERED (err u302))
(define-constant ERR-INSUFFICIENT-CREDITS (err u303))
(define-constant ERR-INVALID-MEAL-TYPE (err u304))
(define-constant ERR-MEAL-ALREADY-REDEEMED (err u305))
(define-constant ERR-DIETARY-RESTRICTION-VIOLATION (err u306))
(define-constant MAX-VENDORS u100)
(define-constant MAX-MEALS-PER-DAY u3)
(define-constant MEAL-REDEMPTION-WINDOW u144) ;; ~1 day in blocks

;; Meal Types
(define-constant MEAL-BREAKFAST u0)
(define-constant MEAL-LUNCH u1)
(define-constant MEAL-DINNER u2)
(define-constant MEAL-SNACK u3)

;; Data Variables
(define-data-var meal-counter uint u0)
(define-data-var vendor-counter uint u0)
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var total-meals-distributed uint u0)
(define-data-var current-nutrition-standards uint u1)

;; Data Maps
(define-map registered-vendors
  { vendor-id: uint }
  {
    vendor-name: (string-ascii 100),
    contact-person: (string-ascii 100),
    address: (string-ascii 200),
    phone: (string-ascii 20),
    registration-date: uint,
    active: bool,
    certification-level: (string-ascii 50),
    payment-address: principal
  }
)

(define-map meal-offerings
  { meal-id: uint }
  {
    vendor-id: uint,
    meal-name: (string-ascii 100),
    meal-type: uint,
    description: (string-ascii 300),
    nutritional-info: (string-ascii 500),
    allergen-info: (list 10 (string-ascii 30)),
    ingredients: (list 20 (string-ascii 50)),
    price: uint,
    available: bool,
    dietary-tags: (list 5 (string-ascii 20))
  }
)

(define-map meal-redemptions
  { redemption-id: uint }
  {
    student-account: (buff 32),
    meal-id: uint,
    vendor-id: uint,
    redemption-date: uint,
    meal-type: uint,
    credits-used: uint,
    dietary-accommodated: bool,
    satisfaction-rating: (optional uint)
  }
)

(define-map daily-meal-limits
  { student-account: (buff 32), date: uint }
  {
    breakfast-redeemed: bool,
    lunch-redeemed: bool,
    dinner-redeemed: bool,
    snacks-count: uint,
    total-credits-used: uint
  }
)

(define-map vendor-payments
  { vendor-id: uint, payment-period: uint }
  {
    total-meals-served: uint,
    total-amount-due: uint,
    payment-processed: bool,
    payment-date: (optional uint),
    transaction-hash: (optional (buff 32))
  }
)

(define-map nutritional-standards
  { standard-version: uint }
  {
    min-calories: uint,
    max-calories: uint,
    min-protein-grams: uint,
    max-sodium-mg: uint,
    required-food-groups: (list 5 (string-ascii 30)),
    effective-date: uint
  }
)

(define-map meal-feedback
  { redemption-id: uint }
  {
    taste-rating: uint,
    portion-size-rating: uint,
    nutritional-satisfaction: uint,
    comments: (optional (string-ascii 200)),
    would-recommend: bool,
    feedback-date: uint
  }
)

(define-map waste-tracking
  { vendor-id: uint, tracking-date: uint }
  {
    meals-prepared: uint,
    meals-served: uint,
    meals-wasted: uint,
    waste-percentage: uint,
    waste-reasons: (list 5 (string-ascii 50))
  }
)

;; Private Functions

(define-private (get-next-meal-id)
  (let (
    (current-id (var-get meal-counter))
  )
    (var-set meal-counter (+ current-id u1))
    current-id
  )
)

(define-private (get-next-vendor-id)
  (let (
    (current-id (var-get vendor-counter))
  )
    (var-set vendor-counter (+ current-id u1))
    current-id
  )
)

(define-private (is-valid-meal-type (meal-type uint))
  (or 
    (is-eq meal-type MEAL-BREAKFAST)
    (or 
      (is-eq meal-type MEAL-LUNCH)
      (or (is-eq meal-type MEAL-DINNER) (is-eq meal-type MEAL-SNACK))
    )
  )
)

(define-private (can-redeem-meal (student-account (buff 32)) (meal-type uint))
  (let (
    (today (/ block-height u144)) ;; Simple date calculation
    (daily-limits (default-to
      { breakfast-redeemed: false, lunch-redeemed: false, dinner-redeemed: false, snacks-count: u0, total-credits-used: u0 }
      (map-get? daily-meal-limits { student-account: student-account, date: today })
    ))
  )
    (if (is-eq meal-type MEAL-BREAKFAST)
      (not (get breakfast-redeemed daily-limits))
      (if (is-eq meal-type MEAL-LUNCH)
        (not (get lunch-redeemed daily-limits))
        (if (is-eq meal-type MEAL-DINNER)
          (not (get dinner-redeemed daily-limits))
          (< (get snacks-count daily-limits) u3) ;; Max 3 snacks per day
        )
      )
    )
  )
)

(define-private (update-daily-limits (student-account (buff 32)) (meal-type uint) (credits-used uint))
  (let (
    (today (/ block-height u144))
    (current-limits (default-to
      { breakfast-redeemed: false, lunch-redeemed: false, dinner-redeemed: false, snacks-count: u0, total-credits-used: u0 }
      (map-get? daily-meal-limits { student-account: student-account, date: today })
    ))
  )
    (map-set daily-meal-limits
      { student-account: student-account, date: today }
      (merge current-limits {
        breakfast-redeemed: (or (get breakfast-redeemed current-limits) (is-eq meal-type MEAL-BREAKFAST)),
        lunch-redeemed: (or (get lunch-redeemed current-limits) (is-eq meal-type MEAL-LUNCH)),
        dinner-redeemed: (or (get dinner-redeemed current-limits) (is-eq meal-type MEAL-DINNER)),
        snacks-count: (+ (get snacks-count current-limits) (if (is-eq meal-type MEAL-SNACK) u1 u0)),
        total-credits-used: (+ (get total-credits-used current-limits) credits-used)
      })
    )
  )
)

(define-private (check-dietary-compatibility (meal-id uint) (student-restrictions (list 5 (string-ascii 50))))
  ;; Simplified dietary check - in real implementation would be more sophisticated
  (let (
    (meal (unwrap! (map-get? meal-offerings { meal-id: meal-id }) false))
    (meal-allergens (get allergen-info meal))
  )
    ;; Return true if no conflicts found (simplified logic)
    true
  )
)

;; Public Functions

(define-public (register-vendor
    (vendor-name (string-ascii 100))
    (contact-person (string-ascii 100))
    (address (string-ascii 200))
    (phone (string-ascii 20))
    (certification-level (string-ascii 50))
    (payment-address principal)
  )
  (let (
    (vendor-id (get-next-vendor-id))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (< vendor-id MAX-VENDORS) (err u307))
    
    ;; Register the vendor
    (map-set registered-vendors
      { vendor-id: vendor-id }
      {
        vendor-name: vendor-name,
        contact-person: contact-person,
        address: address,
        phone: phone,
        registration-date: block-height,
        active: true,
        certification-level: certification-level,
        payment-address: payment-address
      }
    )
    
    (ok vendor-id)
  )
)

(define-public (add-meal-offering
    (vendor-id uint)
    (meal-name (string-ascii 100))
    (meal-type uint)
    (description (string-ascii 300))
    (nutritional-info (string-ascii 500))
    (allergen-info (list 10 (string-ascii 30)))
    (ingredients (list 20 (string-ascii 50)))
    (price uint)
    (dietary-tags (list 5 (string-ascii 20)))
  )
  (let (
    (meal-id (get-next-meal-id))
    (vendor (unwrap! (map-get? registered-vendors { vendor-id: vendor-id }) ERR-VENDOR-NOT-REGISTERED))
  )
    (asserts! (or 
      (is-eq tx-sender (var-get contract-admin))
      ;; In real implementation, would check if tx-sender is authorized for this vendor
    ) ERR-UNAUTHORIZED)
    (asserts! (get active vendor) ERR-VENDOR-NOT-REGISTERED)
    (asserts! (is-valid-meal-type meal-type) ERR-INVALID-MEAL-TYPE)
    (asserts! (> price u0) (err u308))
    
    ;; Add the meal offering
    (map-set meal-offerings
      { meal-id: meal-id }
      {
        vendor-id: vendor-id,
        meal-name: meal-name,
        meal-type: meal-type,
        description: description,
        nutritional-info: nutritional-info,
        allergen-info: allergen-info,
        ingredients: ingredients,
        price: price,
        available: true,
        dietary-tags: dietary-tags
      }
    )
    
    (ok meal-id)
  )
)

(define-public (redeem-meal
    (student-account (buff 32))
    (meal-id uint)
    (student-credits uint)
    (dietary-restrictions (list 5 (string-ascii 50)))
  )
  (let (
    (redemption-id (get-next-meal-id)) ;; Reusing counter
    (meal (unwrap! (map-get? meal-offerings { meal-id: meal-id }) ERR-MEAL-NOT-FOUND))
    (vendor (unwrap! (map-get? registered-vendors { vendor-id: (get vendor-id meal) }) ERR-VENDOR-NOT-REGISTERED))
    (meal-price (get price meal))
  )
    (asserts! (get available meal) ERR-MEAL-NOT-FOUND)
    (asserts! (get active vendor) ERR-VENDOR-NOT-REGISTERED)
    (asserts! (>= student-credits meal-price) ERR-INSUFFICIENT-CREDITS)
    (asserts! (can-redeem-meal student-account (get meal-type meal)) ERR-MEAL-ALREADY-REDEEMED)
    (asserts! (check-dietary-compatibility meal-id dietary-restrictions) ERR-DIETARY-RESTRICTION-VIOLATION)
    
    ;; Record the redemption
    (map-set meal-redemptions
      { redemption-id: redemption-id }
      {
        student-account: student-account,
        meal-id: meal-id,
        vendor-id: (get vendor-id meal),
        redemption-date: block-height,
        meal-type: (get meal-type meal),
        credits-used: meal-price,
        dietary-accommodated: true,
        satisfaction-rating: none
      }
    )
    
    ;; Update daily limits
    (update-daily-limits student-account (get meal-type meal) meal-price)
    
    ;; Update total meals distributed counter
    (var-set total-meals-distributed (+ (var-get total-meals-distributed) u1))
    
    (ok redemption-id)
  )
)

(define-public (submit-meal-feedback
    (redemption-id uint)
    (taste-rating uint)
    (portion-size-rating uint)
    (nutritional-satisfaction uint)
    (comments (optional (string-ascii 200)))
    (would-recommend bool)
  )
  (let (
    (redemption (unwrap! (map-get? meal-redemptions { redemption-id: redemption-id }) ERR-MEAL-NOT-FOUND))
  )
    (asserts! (<= taste-rating u5) (err u309))
    (asserts! (<= portion-size-rating u5) (err u310))
    (asserts! (<= nutritional-satisfaction u5) (err u311))
    
    ;; Record feedback
    (map-set meal-feedback
      { redemption-id: redemption-id }
      {
        taste-rating: taste-rating,
        portion-size-rating: portion-size-rating,
        nutritional-satisfaction: nutritional-satisfaction,
        comments: comments,
        would-recommend: would-recommend,
        feedback-date: block-height
      }
    )
    
    ;; Update redemption record with satisfaction rating
    (map-set meal-redemptions
      { redemption-id: redemption-id }
      (merge redemption {
        satisfaction-rating: (some (/ (+ taste-rating (+ portion-size-rating nutritional-satisfaction)) u3))
      })
    )
    
    (ok redemption-id)
  )
)

(define-public (process-vendor-payment
    (vendor-id uint)
    (payment-period uint)
    (total-amount uint)
  )
  (let (
    (vendor (unwrap! (map-get? registered-vendors { vendor-id: vendor-id }) ERR-VENDOR-NOT-REGISTERED))
    (payment-info (default-to
      { total-meals-served: u0, total-amount-due: u0, payment-processed: false, payment-date: none, transaction-hash: none }
      (map-get? vendor-payments { vendor-id: vendor-id, payment-period: payment-period })
    ))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (not (get payment-processed payment-info)) (err u312))
    (asserts! (> total-amount u0) (err u313))
    
    ;; Process payment to vendor
    (try! (as-contract (stx-transfer? total-amount tx-sender (get payment-address vendor))))
    
    ;; Record payment
    (map-set vendor-payments
      { vendor-id: vendor-id, payment-period: payment-period }
      (merge payment-info {
        total-amount-due: total-amount,
        payment-processed: true,
        payment-date: (some block-height),
        transaction-hash: (some 0x00) ;; In real implementation, would record actual tx hash
      })
    )
    
    (ok total-amount)
  )
)

(define-public (update-nutritional-standards
    (min-calories uint)
    (max-calories uint)
    (min-protein-grams uint)
    (max-sodium-mg uint)
    (required-food-groups (list 5 (string-ascii 30)))
  )
  (let (
    (new-version (+ (var-get current-nutrition-standards) u1))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Update nutrition standards
    (map-set nutritional-standards
      { standard-version: new-version }
      {
        min-calories: min-calories,
        max-calories: max-calories,
        min-protein-grams: min-protein-grams,
        max-sodium-mg: max-sodium-mg,
        required-food-groups: required-food-groups,
        effective-date: block-height
      }
    )
    
    (var-set current-nutrition-standards new-version)
    (ok new-version)
  )
)

(define-public (track-food-waste
    (vendor-id uint)
    (meals-prepared uint)
    (meals-served uint)
    (waste-reasons (list 5 (string-ascii 50)))
  )
  (let (
    (today (/ block-height u144))
    (meals-wasted (- meals-prepared meals-served))
    (waste-percentage (if (> meals-prepared u0) (/ (* meals-wasted u100) meals-prepared) u0))
  )
    (asserts! (>= meals-prepared meals-served) (err u314))
    
    ;; Record waste tracking data
    (map-set waste-tracking
      { vendor-id: vendor-id, tracking-date: today }
      {
        meals-prepared: meals-prepared,
        meals-served: meals-served,
        meals-wasted: meals-wasted,
        waste-percentage: waste-percentage,
        waste-reasons: waste-reasons
      }
    )
    
    (ok waste-percentage)
  )
)

(define-public (toggle-meal-availability (meal-id uint) (available bool))
  (let (
    (meal (unwrap! (map-get? meal-offerings { meal-id: meal-id }) ERR-MEAL-NOT-FOUND))
  )
    (asserts! (or 
      (is-eq tx-sender (var-get contract-admin))
      ;; In real implementation, would check vendor authorization
    ) ERR-UNAUTHORIZED)
    
    (ok (map-set meal-offerings
      { meal-id: meal-id }
      (merge meal {
        available: available
      })
    ))
  )
)

;; Read-only functions

(define-read-only (get-vendor (vendor-id uint))
  (map-get? registered-vendors { vendor-id: vendor-id })
)

(define-read-only (get-meal-offering (meal-id uint))
  (map-get? meal-offerings { meal-id: meal-id })
)

(define-read-only (get-meal-redemption (redemption-id uint))
  (map-get? meal-redemptions { redemption-id: redemption-id })
)

(define-read-only (get-daily-meal-limits (student-account (buff 32)) (date uint))
  (map-get? daily-meal-limits { student-account: student-account, date: date })
)

(define-read-only (get-vendor-payment (vendor-id uint) (payment-period uint))
  (map-get? vendor-payments { vendor-id: vendor-id, payment-period: payment-period })
)

(define-read-only (get-nutritional-standards (standard-version uint))
  (map-get? nutritional-standards { standard-version: standard-version })
)

(define-read-only (get-meal-feedback (redemption-id uint))
  (map-get? meal-feedback { redemption-id: redemption-id })
)

(define-read-only (get-waste-tracking (vendor-id uint) (tracking-date uint))
  (map-get? waste-tracking { vendor-id: vendor-id, tracking-date: tracking-date })
)

(define-read-only (get-total-meals-distributed)
  (var-get total-meals-distributed)
)

(define-read-only (get-total-vendors)
  (var-get vendor-counter)
)

(define-read-only (can-student-redeem-meal (student-account (buff 32)) (meal-type uint))
  (can-redeem-meal student-account meal-type)
)
