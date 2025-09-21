;; School Lunch Funding - Student Verification Contract
;; Verify eligible students while maintaining privacy

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-STUDENT-NOT-FOUND (err u201))
(define-constant ERR-SCHOOL-NOT-REGISTERED (err u202))
(define-constant ERR-INVALID-ELIGIBILITY-TIER (err u203))
(define-constant ERR-STUDENT-ALREADY-REGISTERED (err u204))
(define-constant ERR-INSUFFICIENT-CREDITS (err u205))
(define-constant ERR-VERIFICATION-EXPIRED (err u206))
(define-constant MAX-SCHOOLS u500)
(define-constant MAX-STUDENTS-PER-SCHOOL u2000)
(define-constant VERIFICATION-VALIDITY-PERIOD u4320) ;; ~30 days in blocks

;; Eligibility Tiers
(define-constant TIER-FREE u0)     ;; 100% free meals
(define-constant TIER-REDUCED u1)  ;; Reduced price meals
(define-constant TIER-PAID u2)     ;; Full price meals

;; Data Variables
(define-data-var school-counter uint u0)
(define-data-var student-counter uint u0)
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var total-eligible-students uint u0)
(define-data-var current-school-year uint u2024)

;; Data Maps
(define-map registered-schools
  { school-id: uint }
  {
    school-name: (string-ascii 100),
    district: (string-ascii 100),
    admin-address: principal,
    registration-date: uint,
    active: bool,
    student-count: uint,
    verification-key: (buff 32)
  }
)

(define-map student-records
  { student-hash: (buff 32) }
  {
    school-id: uint,
    eligibility-tier: uint,
    grade-level: uint,
    enrollment-date: uint,
    verification-date: uint,
    verification-expiry: uint,
    active: bool,
    meal-credits: uint,
    dietary-restrictions: (list 5 (string-ascii 50))
  }
)

(define-map eligibility-verifications
  { student-hash: (buff 32), verifier: principal }
  {
    verification-date: uint,
    income-verification: bool,
    document-hash: (buff 32),
    verified-tier: uint,
    notes: (optional (string-ascii 200))
  }
)

(define-map anonymous-student-accounts
  { account-id: (buff 32) }
  {
    student-hash: (buff 32),
    meal-credits: uint,
    last-credit-update: uint,
    account-active: bool
  }
)

(define-map school-statistics
  { school-id: uint, school-year: uint }
  {
    total-enrolled: uint,
    free-eligible: uint,
    reduced-eligible: uint,
    paid-students: uint,
    total-credits-distributed: uint
  }
)

(define-map privacy-consent
  { student-hash: (buff 32) }
  {
    consent-given: bool,
    consent-date: uint,
    parent-guardian: (optional principal),
    data-sharing-allowed: bool
  }
)

(define-map income-verifications
  { verification-id: uint }
  {
    student-hash: (buff 32),
    household-size: uint,
    income-bracket: uint, ;; 1-5 scale for privacy
    verification-date: uint,
    verifier: principal,
    documentation-provided: bool
  }
)

;; Private Functions

(define-private (get-next-school-id)
  (let (
    (current-id (var-get school-counter))
  )
    (var-set school-counter (+ current-id u1))
    current-id
  )
)

(define-private (get-next-student-id)
  (let (
    (current-id (var-get student-counter))
  )
    (var-set student-counter (+ current-id u1))
    current-id
  )
)

(define-private (is-valid-eligibility-tier (tier uint))
  (or (is-eq tier TIER-FREE) (or (is-eq tier TIER-REDUCED) (is-eq tier TIER-PAID)))
)

(define-private (calculate-meal-credits (tier uint) (grade-level uint))
  ;; Calculate meal credits based on tier and grade level
  (let (
    (base-credits (if (<= grade-level u5) u50 u60)) ;; Elementary vs Secondary
  )
    (if (is-eq tier TIER-FREE)
      base-credits
      (if (is-eq tier TIER-REDUCED)
        (/ (* base-credits u3) u4) ;; 75% of full credits
        (/ base-credits u2) ;; 50% of full credits for paid tier
      )
    )
  )
)

(define-private (is-verification-valid (student-hash (buff 32)))
  (match (map-get? student-records { student-hash: student-hash })
    record (> (get verification-expiry record) block-height)
    false
  )
)

(define-private (generate-anonymous-account-id (student-hash (buff 32)))
  ;; Generate anonymous account ID from student hash + block height
  ;; In real implementation, would use more sophisticated privacy-preserving method
  (hash160 (concat student-hash (unwrap! (to-consensus-buff? block-height) 0x00)))
)

(define-private (update-school-statistics (school-id uint) (tier uint))
  (let (
    (year (var-get current-school-year))
    (current-stats (default-to
      { total-enrolled: u0, free-eligible: u0, reduced-eligible: u0, paid-students: u0, total-credits-distributed: u0 }
      (map-get? school-statistics { school-id: school-id, school-year: year })
    ))
  )
    (map-set school-statistics
      { school-id: school-id, school-year: year }
      (merge current-stats {
        total-enrolled: (+ (get total-enrolled current-stats) u1),
        free-eligible: (+ (get free-eligible current-stats) (if (is-eq tier TIER-FREE) u1 u0)),
        reduced-eligible: (+ (get reduced-eligible current-stats) (if (is-eq tier TIER-REDUCED) u1 u0)),
        paid-students: (+ (get paid-students current-stats) (if (is-eq tier TIER-PAID) u1 u0))
      })
    )
  )
)

;; Public Functions

(define-public (register-school
    (school-name (string-ascii 100))
    (district (string-ascii 100))
    (admin-address principal)
    (verification-key (buff 32))
  )
  (let (
    (school-id (get-next-school-id))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (< school-id MAX-SCHOOLS) (err u207))
    
    ;; Register the school
    (map-set registered-schools
      { school-id: school-id }
      {
        school-name: school-name,
        district: district,
        admin-address: admin-address,
        registration-date: block-height,
        active: true,
        student-count: u0,
        verification-key: verification-key
      }
    )
    
    (ok school-id)
  )
)

(define-public (register-student
    (student-hash (buff 32))
    (school-id uint)
    (eligibility-tier uint)
    (grade-level uint)
    (dietary-restrictions (list 5 (string-ascii 50)))
  )
  (let (
    (school (unwrap! (map-get? registered-schools { school-id: school-id }) ERR-SCHOOL-NOT-REGISTERED))
    (meal-credits (calculate-meal-credits eligibility-tier grade-level))
  )
    (asserts! (or 
      (is-eq tx-sender (get admin-address school))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR-UNAUTHORIZED)
    (asserts! (get active school) ERR-SCHOOL-NOT-REGISTERED)
    (asserts! (is-valid-eligibility-tier eligibility-tier) ERR-INVALID-ELIGIBILITY-TIER)
    (asserts! (is-none (map-get? student-records { student-hash: student-hash })) ERR-STUDENT-ALREADY-REGISTERED)
    (asserts! (< (get student-count school) MAX-STUDENTS-PER-SCHOOL) (err u208))
    
    ;; Register the student
    (map-set student-records
      { student-hash: student-hash }
      {
        school-id: school-id,
        eligibility-tier: eligibility-tier,
        grade-level: grade-level,
        enrollment-date: block-height,
        verification-date: block-height,
        verification-expiry: (+ block-height VERIFICATION-VALIDITY-PERIOD),
        active: true,
        meal-credits: meal-credits,
        dietary-restrictions: dietary-restrictions
      }
    )
    
    ;; Create anonymous account
    (let (
      (account-id (generate-anonymous-account-id student-hash))
    )
      (map-set anonymous-student-accounts
        { account-id: account-id }
        {
          student-hash: student-hash,
          meal-credits: meal-credits,
          last-credit-update: block-height,
          account-active: true
        }
      )
    )
    
    ;; Update school student count
    (map-set registered-schools
      { school-id: school-id }
      (merge school {
        student-count: (+ (get student-count school) u1)
      })
    )
    
    ;; Update statistics
    (update-school-statistics school-id eligibility-tier)
    
    ;; Update total eligible students
    (var-set total-eligible-students (+ (var-get total-eligible-students) u1))
    
    (ok student-hash)
  )
)

(define-public (verify-eligibility
    (student-hash (buff 32))
    (income-verification bool)
    (document-hash (buff 32))
    (verified-tier uint)
    (notes (optional (string-ascii 200)))
  )
  (let (
    (verifier tx-sender)
    (student (unwrap! (map-get? student-records { student-hash: student-hash }) ERR-STUDENT-NOT-FOUND))
  )
    (asserts! (is-valid-eligibility-tier verified-tier) ERR-INVALID-ELIGIBILITY-TIER)
    
    ;; Record verification
    (map-set eligibility-verifications
      { student-hash: student-hash, verifier: verifier }
      {
        verification-date: block-height,
        income-verification: income-verification,
        document-hash: document-hash,
        verified-tier: verified-tier,
        notes: notes
      }
    )
    
    ;; Update student record if tier changed
    (if (not (is-eq (get eligibility-tier student) verified-tier))
      (let (
        (new-credits (calculate-meal-credits verified-tier (get grade-level student)))
      )
        (map-set student-records
          { student-hash: student-hash }
          (merge student {
            eligibility-tier: verified-tier,
            verification-date: block-height,
            verification-expiry: (+ block-height VERIFICATION-VALIDITY-PERIOD),
            meal-credits: new-credits
          })
        )
      )
      true
    )
    
    (ok verified-tier)
  )
)

(define-public (add-meal-credits
    (student-hash (buff 32))
    (additional-credits uint)
  )
  (let (
    (student (unwrap! (map-get? student-records { student-hash: student-hash }) ERR-STUDENT-NOT-FOUND))
    (school (unwrap! (map-get? registered-schools { school-id: (get school-id student) }) ERR-SCHOOL-NOT-REGISTERED))
  )
    (asserts! (or 
      (is-eq tx-sender (get admin-address school))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR-UNAUTHORIZED)
    (asserts! (get active student) ERR-STUDENT-NOT-FOUND)
    (asserts! (> additional-credits u0) (err u209))
    
    ;; Add credits to student record
    (map-set student-records
      { student-hash: student-hash }
      (merge student {
        meal-credits: (+ (get meal-credits student) additional-credits)
      })
    )
    
    (ok (+ (get meal-credits student) additional-credits))
  )
)

(define-public (set-privacy-consent
    (student-hash (buff 32))
    (consent-given bool)
    (parent-guardian (optional principal))
    (data-sharing-allowed bool)
  )
  (begin
    (asserts! (is-some (map-get? student-records { student-hash: student-hash })) ERR-STUDENT-NOT-FOUND)
    
    (ok (map-set privacy-consent
      { student-hash: student-hash }
      {
        consent-given: consent-given,
        consent-date: block-height,
        parent-guardian: parent-guardian,
        data-sharing-allowed: data-sharing-allowed
      }
    ))
  )
)

(define-public (update-dietary-restrictions
    (student-hash (buff 32))
    (new-restrictions (list 5 (string-ascii 50)))
  )
  (let (
    (student (unwrap! (map-get? student-records { student-hash: student-hash }) ERR-STUDENT-NOT-FOUND))
  )
    (ok (map-set student-records
      { student-hash: student-hash }
      (merge student {
        dietary-restrictions: new-restrictions
      })
    ))
  )
)

(define-public (deactivate-student (student-hash (buff 32)))
  (let (
    (student (unwrap! (map-get? student-records { student-hash: student-hash }) ERR-STUDENT-NOT-FOUND))
    (school (unwrap! (map-get? registered-schools { school-id: (get school-id student) }) ERR-SCHOOL-NOT-REGISTERED))
  )
    (asserts! (or 
      (is-eq tx-sender (get admin-address school))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR-UNAUTHORIZED)
    
    (ok (map-set student-records
      { student-hash: student-hash }
      (merge student {
        active: false
      })
    ))
  )
)

(define-public (renew-verification (student-hash (buff 32)))
  (let (
    (student (unwrap! (map-get? student-records { student-hash: student-hash }) ERR-STUDENT-NOT-FOUND))
    (school (unwrap! (map-get? registered-schools { school-id: (get school-id student) }) ERR-SCHOOL-NOT-REGISTERED))
  )
    (asserts! (or 
      (is-eq tx-sender (get admin-address school))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR-UNAUTHORIZED)
    
    (ok (map-set student-records
      { student-hash: student-hash }
      (merge student {
        verification-date: block-height,
        verification-expiry: (+ block-height VERIFICATION-VALIDITY-PERIOD)
      })
    ))
  )
)

;; Read-only functions

(define-read-only (get-school (school-id uint))
  (map-get? registered-schools { school-id: school-id })
)

(define-read-only (get-student (student-hash (buff 32)))
  (map-get? student-records { student-hash: student-hash })
)

(define-read-only (get-eligibility-verification (student-hash (buff 32)) (verifier principal))
  (map-get? eligibility-verifications { student-hash: student-hash, verifier: verifier })
)

(define-read-only (get-anonymous-account (account-id (buff 32)))
  (map-get? anonymous-student-accounts { account-id: account-id })
)

(define-read-only (get-school-statistics (school-id uint) (school-year uint))
  (map-get? school-statistics { school-id: school-id, school-year: school-year })
)

(define-read-only (get-privacy-consent (student-hash (buff 32)))
  (map-get? privacy-consent { student-hash: student-hash })
)

(define-read-only (is-student-eligible (student-hash (buff 32)))
  (match (map-get? student-records { student-hash: student-hash })
    student (and (get active student) (is-verification-valid student-hash))
    false
  )
)

(define-read-only (get-total-eligible-students)
  (var-get total-eligible-students)
)

(define-read-only (get-total-schools)
  (var-get school-counter)
)

(define-read-only (check-verification-status (student-hash (buff 32)))
  (is-verification-valid student-hash)
)
