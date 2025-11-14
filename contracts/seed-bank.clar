;; Farmers' Emergency Seed Bank Smart Contract
;; A decentralized lending platform for agricultural seed loans with harvest-based repayment

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-insufficient-funds (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-loan-not-approved (err u106))
(define-constant err-loan-already-approved (err u107))
(define-constant err-farmer-not-verified (err u108))
(define-constant err-repayment-exceeds-balance (err u109))
(define-constant err-loan-already-repaid (err u110))
(define-constant err-invalid-status (err u111))

;; Data Variables
(define-data-var bank-balance uint u0)
(define-data-var total-loans-issued uint u0)
(define-data-var total-loans-repaid uint u0)
(define-data-var next-loan-id uint u1)

;; Data Maps

;; Farmer registration and profile data
(define-map farmers
  principal
  {
    registered-at: uint,
    verified: bool,
    total-loans-taken: uint,
    total-repaid: uint,
    active-loans: uint,
    credit-score: uint,
    default-count: uint
  }
)

;; Loan records with complete lifecycle tracking
(define-map loans
  uint
  {
    farmer: principal,
    amount: uint,
    interest-rate: uint,
    total-due: uint,
    amount-repaid: uint,
    seed-type: (string-ascii 50),
    requested-at: uint,
    approved-at: uint,
    expected-harvest: uint,
    status: (string-ascii 20),
    is-emergency: bool,
    grace-period-end: uint
  }
)

;; Track active loan IDs per farmer
(define-map farmer-loans
  { farmer: principal, loan-id: uint }
  bool
)

;; Repayment transaction history
(define-map repayment-records
  { loan-id: uint, sequence: uint }
  {
    amount: uint,
    timestamp: uint,
    remaining-balance: uint
  }
)

;; Counter for repayment sequences per loan
(define-map loan-repayment-count
  uint
  uint
)

;; Private Functions

;; Calculate total amount due including interest
(define-private (calculate-total-due (principal-amount uint) (interest-rate uint))
  (let
    (
      (interest (/ (* principal-amount interest-rate) u10000))
    )
    (+ principal-amount interest)
  )
)

;; Update farmer credit score based on repayment behavior
(define-private (update-credit-score (farmer principal) (on-time bool))
  (let
    (
      (farmer-data (unwrap! (map-get? farmers farmer) false))
      (current-score (get credit-score farmer-data))
      (new-score (if on-time
                    (if (< current-score u1000) (+ current-score u50) current-score)
                    (if (> current-score u50) (- current-score u100) u0)))
    )
    (map-set farmers
      farmer
      (merge farmer-data { credit-score: new-score })
    )
    true
  )
)

;; Check if farmer is eligible for loans
(define-private (is-farmer-eligible (farmer principal))
  (let
    (
      (farmer-data (unwrap! (map-get? farmers farmer) false))
    )
    (and
      (get verified farmer-data)
      (< (get active-loans farmer-data) u5)
      (< (get default-count farmer-data) u3)
      (>= (get credit-score farmer-data) u300)
    )
  )
)

;; Public Functions

;; Register a new farmer to the platform
(define-public (register-farmer)
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? farmers caller)) err-already-exists)
    (ok (map-set farmers
      caller
      {
        registered-at: burn-block-height,
        verified: false,
        total-loans-taken: u0,
        total-repaid: u0,
        active-loans: u0,
        credit-score: u500,
        default-count: u0
      }
    ))
  )
)

;; Admin function to verify a registered farmer
(define-public (verify-farmer (farmer principal))
  (let
    (
      (farmer-data (unwrap! (map-get? farmers farmer) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set farmers
      farmer
      (merge farmer-data { verified: true })
    ))
  )
)

;; Farmer requests a seed loan
(define-public (request-loan 
  (amount uint) 
  (seed-type (string-ascii 50)) 
  (expected-harvest uint)
  (interest-rate uint))
  (let
    (
      (caller tx-sender)
      (farmer-data (unwrap! (map-get? farmers caller) err-not-found))
      (loan-id (var-get next-loan-id))
      (total-due (calculate-total-due amount interest-rate))
      (grace-period (+ expected-harvest u144))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (get verified farmer-data) err-farmer-not-verified)
    (asserts! (is-farmer-eligible caller) err-unauthorized)
    
    (map-set loans
      loan-id
      {
        farmer: caller,
        amount: amount,
        interest-rate: interest-rate,
        total-due: total-due,
        amount-repaid: u0,
        seed-type: seed-type,
        requested-at: burn-block-height,
        approved-at: u0,
        expected-harvest: expected-harvest,
        status: "pending",
        is-emergency: false,
        grace-period-end: grace-period
      }
    )
    
    (map-set farmer-loans
      { farmer: caller, loan-id: loan-id }
      true
    )
    
    (map-set loan-repayment-count loan-id u0)
    
    (var-set next-loan-id (+ loan-id u1))
    
    (map-set farmers
      caller
      (merge farmer-data { 
        total-loans-taken: (+ (get total-loans-taken farmer-data) u1),
        active-loans: (+ (get active-loans farmer-data) u1)
      })
    )
    
    (ok loan-id)
  )
)

;; Admin approves and disburses a loan
(define-public (approve-loan (loan-id uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans loan-id) err-not-found))
      (farmer (get farmer loan-data))
      (amount (get amount loan-data))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status loan-data) "pending") err-loan-already-approved)
    (asserts! (>= (var-get bank-balance) amount) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? amount tx-sender farmer)))
    
    (var-set bank-balance (- (var-get bank-balance) amount))
    (var-set total-loans-issued (+ (var-get total-loans-issued) u1))
    
    (ok (map-set loans
      loan-id
      (merge loan-data { 
        status: "active",
        approved-at: burn-block-height
      })
    ))
  )
)

;; Farmer makes a repayment on their loan
(define-public (make-repayment (loan-id uint) (payment-amount uint))
  (let
    (
      (caller tx-sender)
      (loan-data (unwrap! (map-get? loans loan-id) err-not-found))
      (farmer (get farmer loan-data))
      (total-due (get total-due loan-data))
      (amount-repaid (get amount-repaid loan-data))
      (remaining (- total-due amount-repaid))
      (new-repaid (+ amount-repaid payment-amount))
      (repayment-seq (default-to u0 (map-get? loan-repayment-count loan-id)))
      (on-time (<= burn-block-height (get grace-period-end loan-data)))
    )
    (asserts! (is-eq caller farmer) err-unauthorized)
    (asserts! (is-eq (get status loan-data) "active") err-invalid-status)
    (asserts! (> payment-amount u0) err-invalid-amount)
    (asserts! (<= payment-amount remaining) err-repayment-exceeds-balance)
    
    (try! (stx-transfer? payment-amount caller (as-contract tx-sender)))
    
    (var-set bank-balance (+ (var-get bank-balance) payment-amount))
    
    (map-set repayment-records
      { loan-id: loan-id, sequence: (+ repayment-seq u1) }
      {
        amount: payment-amount,
        timestamp: burn-block-height,
        remaining-balance: (- remaining payment-amount)
      }
    )
    
    (map-set loan-repayment-count loan-id (+ repayment-seq u1))
    
    (if (is-eq new-repaid total-due)
      (begin
        (map-set loans
          loan-id
          (merge loan-data { 
            amount-repaid: new-repaid,
            status: "repaid"
          })
        )
        (let
          (
            (farmer-data (unwrap! (map-get? farmers farmer) err-not-found))
          )
          (map-set farmers
            farmer
            (merge farmer-data { 
              total-repaid: (+ (get total-repaid farmer-data) u1),
              active-loans: (- (get active-loans farmer-data) u1)
            })
          )
          (var-set total-loans-repaid (+ (var-get total-loans-repaid) u1))
        )
      )
      (map-set loans
        loan-id
        (merge loan-data { amount-repaid: new-repaid })
      )
    )
    
    (update-credit-score farmer on-time)
    
    (ok true)
  )
)

;; Deposit funds to the seed bank
(define-public (deposit-to-bank (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set bank-balance (+ (var-get bank-balance) amount))
    (ok true)
  )
)

;; Admin withdraws funds from the bank
(define-public (withdraw-from-bank (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= (var-get bank-balance) amount) err-insufficient-funds)
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (var-set bank-balance (- (var-get bank-balance) amount))
    (ok true)
  )
)

;; Mark a loan as emergency priority
(define-public (mark-loan-emergency (loan-id uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans loan-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set loans
      loan-id
      (merge loan-data { is-emergency: true })
    ))
  )
)

;; Read-only Functions

;; Get loan details by ID
(define-read-only (get-loan-details (loan-id uint))
  (map-get? loans loan-id)
)

;; Get farmer information
(define-read-only (get-farmer-info (farmer principal))
  (map-get? farmers farmer)
)

;; Get current bank balance
(define-read-only (get-bank-balance)
  (ok (var-get bank-balance))
)

;; Get total loans issued
(define-read-only (get-total-loans-issued)
  (ok (var-get total-loans-issued))
)

;; Get total loans repaid
(define-read-only (get-total-loans-repaid)
  (ok (var-get total-loans-repaid))
)

;; Check if farmer has an active loan
(define-read-only (get-farmer-active-loan (farmer principal) (loan-id uint))
  (default-to false (map-get? farmer-loans { farmer: farmer, loan-id: loan-id }))
)

;; Get repayment record for a specific loan and sequence
(define-read-only (get-repayment-record (loan-id uint) (sequence uint))
  (map-get? repayment-records { loan-id: loan-id, sequence: sequence })
)

;; Get total number of repayments made on a loan
(define-read-only (get-loan-repayment-count (loan-id uint))
  (ok (default-to u0 (map-get? loan-repayment-count loan-id)))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; title: seed-bank
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

