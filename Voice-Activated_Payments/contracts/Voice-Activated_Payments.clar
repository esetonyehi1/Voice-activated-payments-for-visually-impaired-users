;; Voice-Activated Payment Smart Contract
;; Designed for accessibility - handles payment logic for voice-controlled transactions

;; Define constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-balance (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-payment-failed (err u103))
(define-constant err-user-not-found (err u104))
(define-constant err-invalid-recipient (err u105))

;; Define data variables
(define-data-var contract-enabled bool true)
(define-data-var min-payment-amount uint u1000) ;; Minimum payment in microSTX

;; Define data maps
(define-map user-profiles 
  { user-address: principal }
  {
    nickname: (string-ascii 50),
    voice-signature: (string-ascii 100),
    balance: uint,
    payment-limit: uint,
    enabled: bool
  })

(define-map nickname-to-address
  { nickname: (string-ascii 50) }
  { user-address: principal })

(define-map payment-history
  { payment-id: uint }
  {
    from: principal,
    to: principal,
    amount: uint,
    timestamp: uint,
    voice-command: (string-ascii 200),
    status: (string-ascii 20)
  })

(define-map merchant-registry
  { merchant-name: (string-ascii 50) }
  {
    address: principal,
    verified: bool,
    category: (string-ascii 30)
  })

(define-data-var payment-counter uint u0)

;; Register user profile for voice payments
(define-public (register-user (nickname (string-ascii 50)) (voice-sig (string-ascii 100)) (payment-limit uint))
  (let ((user tx-sender))
    (map-set user-profiles
      { user-address: user }
      {
        nickname: nickname,
        voice-signature: voice-sig,
        balance: u0,
        payment-limit: payment-limit,
        enabled: true
      })
    (map-set nickname-to-address
      { nickname: nickname }
      { user-address: user })
    (ok true)))

;; Add funds to user account
(define-public (add-funds (amount uint))
  (let 
    ((user tx-sender)
     (current-profile (unwrap! (map-get? user-profiles { user-address: user }) err-user-not-found)))
    (if (> amount u0)
      (begin
        (try! (stx-transfer? amount user (as-contract tx-sender)))
        (map-set user-profiles
          { user-address: user }
          (merge current-profile { balance: (+ (get balance current-profile) amount) }))
        (ok amount))
      err-invalid-amount)))

;; Process voice-activated payment
(define-public (voice-payment 
  (recipient-nickname (string-ascii 50)) 
  (amount uint) 
  (voice-command (string-ascii 200)))
  (let 
    ((sender tx-sender)
     (sender-profile (unwrap! (map-get? user-profiles { user-address: sender }) err-user-not-found))
     (payment-id (+ (var-get payment-counter) u1)))
    
    ;; Validate payment
    (asserts! (var-get contract-enabled) err-payment-failed)
    (asserts! (get enabled sender-profile) err-payment-failed)
    (asserts! (>= amount (var-get min-payment-amount)) err-invalid-amount)
    (asserts! (<= amount (get payment-limit sender-profile)) err-invalid-amount)
    (asserts! (>= (get balance sender-profile) amount) err-insufficient-balance)
    
    ;; Find recipient by nickname
    (let ((recipient-address (unwrap! (find-user-by-nickname recipient-nickname) err-invalid-recipient)))
      (let ((recipient-profile (unwrap! (map-get? user-profiles { user-address: recipient-address }) err-invalid-recipient)))
        
        ;; Process the payment
        (map-set user-profiles
          { user-address: sender }
          (merge sender-profile { balance: (- (get balance sender-profile) amount) }))
        
        (map-set user-profiles
          { user-address: recipient-address }
          (merge recipient-profile { balance: (+ (get balance recipient-profile) amount) }))
        
        ;; Record payment history
        (map-set payment-history
          { payment-id: payment-id }
          {
            from: sender,
            to: recipient-address,
            amount: amount,
            timestamp: stacks-block-height,
            voice-command: voice-command,
            status: "completed"
          })
        
        (var-set payment-counter payment-id)
        (ok payment-id)))))

;; Pay to merchant by name (accessibility feature)
(define-public (pay-merchant 
  (merchant-name (string-ascii 50)) 
  (amount uint) 
  (voice-command (string-ascii 200)))
  (let 
    ((sender tx-sender)
     (sender-profile (unwrap! (map-get? user-profiles { user-address: sender }) err-user-not-found))
     (merchant-info (unwrap! (map-get? merchant-registry { merchant-name: merchant-name }) err-invalid-recipient))
     (payment-id (+ (var-get payment-counter) u1)))
    
    ;; Validate payment
    (asserts! (var-get contract-enabled) err-payment-failed)
    (asserts! (get enabled sender-profile) err-payment-failed)
    (asserts! (get verified merchant-info) err-invalid-recipient)
    (asserts! (>= amount (var-get min-payment-amount)) err-invalid-amount)
    (asserts! (<= amount (get payment-limit sender-profile)) err-invalid-amount)
    (asserts! (>= (get balance sender-profile) amount) err-insufficient-balance)
    
    ;; Transfer STX to merchant
    (try! (as-contract (stx-transfer? amount tx-sender (get address merchant-info))))
    
    ;; Update sender balance
    (map-set user-profiles
      { user-address: sender }
      (merge sender-profile { balance: (- (get balance sender-profile) amount) }))
    
    ;; Record payment
    (map-set payment-history
      { payment-id: payment-id }
      {
        from: sender,
        to: (get address merchant-info),
        amount: amount,
        timestamp: stacks-block-height,
        voice-command: voice-command,
        status: "completed"
      })
    
    (var-set payment-counter payment-id)
    (ok payment-id)))

;; Register merchant (admin function)
(define-public (register-merchant 
  (merchant-name (string-ascii 50)) 
  (merchant-address principal) 
  (category (string-ascii 30)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set merchant-registry
      { merchant-name: merchant-name }
      {
        address: merchant-address,
        verified: true,
        category: category
      })
    (ok true)))

;; Withdraw funds
(define-public (withdraw-funds (amount uint))
  (let 
    ((user tx-sender)
     (user-profile (unwrap! (map-get? user-profiles { user-address: user }) err-user-not-found)))
    (asserts! (>= (get balance user-profile) amount) err-insufficient-balance)
    (try! (as-contract (stx-transfer? amount tx-sender user)))
    (map-set user-profiles
      { user-address: user }
      (merge user-profile { balance: (- (get balance user-profile) amount) }))
    (ok amount)))

;; Helper function to find user by nickname
(define-private (find-user-by-nickname (nickname (string-ascii 50)))
  (match (map-get? nickname-to-address { nickname: nickname })
    address-record (ok (get user-address address-record))
    err-user-not-found))

;; Read-only functions for accessibility

;; Get user balance (for voice feedback)
(define-read-only (get-balance (user principal))
  (match (map-get? user-profiles { user-address: user })
    profile (ok (get balance profile))
    err-user-not-found))

;; Get payment history
(define-read-only (get-payment-details (payment-id uint))
  (map-get? payment-history { payment-id: payment-id }))

;; Check merchant info
(define-read-only (get-merchant-info (merchant-name (string-ascii 50)))
  (map-get? merchant-registry { merchant-name: merchant-name }))

;; Get user profile for voice confirmation
(define-read-only (get-user-profile (user principal))
  (map-get? user-profiles { user-address: user }))

;; Emergency functions

;; Disable user account
(define-public (disable-account)
  (let ((user tx-sender))
    (match (map-get? user-profiles { user-address: user })
      profile (begin
        (map-set user-profiles
          { user-address: user }
          (merge profile { enabled: false }))
        (ok true))
      err-user-not-found)))

;; Enable user account
(define-public (enable-account)
  (let ((user tx-sender))
    (match (map-get? user-profiles { user-address: user })
      profile (begin
        (map-set user-profiles
          { user-address: user }
          (merge profile { enabled: true }))
        (ok true))
      err-user-not-found)))

;; Admin function to disable contract
(define-public (toggle-contract (enabled bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-enabled enabled)
    (ok enabled)))