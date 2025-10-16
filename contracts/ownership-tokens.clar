;; ownership-tokens
;; Smart contract for managing tokenized stadium ownership with revenue distribution

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_BALANCE (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_TRANSFER_FAILED (err u103))
(define-constant ERR_NOT_TOKEN_OWNER (err u104))
(define-constant ERR_INVALID_RECIPIENT (err u105))
(define-constant ERR_TOKEN_NOT_FOUND (err u106))
(define-constant ERR_ALREADY_MINTED (err u107))
(define-constant TOKEN_NAME "StadiumOwnership")
(define-constant TOKEN_SYMBOL "STAD")
(define-constant TOKEN_DECIMALS u6)
(define-constant TOTAL_SUPPLY u100000000) ;; 100 million tokens with 6 decimals
(define-constant INITIAL_TOKEN_PRICE u1000000) ;; 1 STX per token (in microSTX)

;; data vars
(define-data-var total-supply uint u0)
(define-data-var tokens-minted uint u0)
(define-data-var revenue-pool uint u0)
(define-data-var last-distribution-time uint u0)
(define-data-var distribution-counter uint u0)
(define-data-var token-price uint INITIAL_TOKEN_PRICE)
(define-data-var contract-paused bool false)

;; data maps
;; Token balances for each principal
(define-map token-balances
  { owner: principal }
  { balance: uint })

;; Token allowances for transfers
(define-map token-allowances
  { owner: principal, spender: principal }
  { allowance: uint })

;; Revenue distribution tracking
(define-map revenue-distributions
  { distribution-id: uint }
  {
    total-amount: uint,
    per-token-amount: uint,
    distribution-time: uint,
    claimed-amount: uint
  })

;; Individual claims tracking
(define-map distribution-claims
  { holder: principal, distribution-id: uint }
  {
    amount: uint,
    claimed: bool,
    claim-time: uint
  })

;; Token holder information
(define-map token-holders
  { holder: principal }
  {
    first-purchase-time: uint,
    total-purchased: uint,
    total-claimed-revenue: uint,
    last-claim-time: uint
  })

;; Stadium revenue tracking
(define-map revenue-sources
  { source-id: uint }
  {
    source-name: (string-utf8 100),
    amount: uint,
    timestamp: uint,
    processed: bool
  })

;; Token transfer history
(define-map transfer-history
  { transfer-id: uint }
  {
    from: principal,
    to: principal,
    amount: uint,
    timestamp: uint
  })

;; public functions

;; Mint new ownership tokens (only contract owner)
(define-public (mint-tokens (recipient principal) (amount uint))
  (let (
    (current-supply (var-get total-supply))
    (new-supply (+ current-supply amount))
    (current-balance (default-to u0 (get balance (map-get? token-balances { owner: recipient }))))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= new-supply TOTAL_SUPPLY) ERR_INVALID_AMOUNT)
    
    ;; Update total supply
    (var-set total-supply new-supply)
    (var-set tokens-minted (+ (var-get tokens-minted) amount))
    
    ;; Update recipient balance
    (map-set token-balances
      { owner: recipient }
      { balance: (+ current-balance amount) })
    
    ;; Track token holder info
    (let (
      (holder-info (default-to { first-purchase-time: current-time, total-purchased: u0, total-claimed-revenue: u0, last-claim-time: u0 }
                                (map-get? token-holders { holder: recipient })))
    )
      (map-set token-holders
        { holder: recipient }
        (merge holder-info {
          total-purchased: (+ (get total-purchased holder-info) amount)
        })))
    
    (ok amount)))

;; Transfer tokens between accounts
(define-public (transfer-tokens (recipient principal) (amount uint))
  (let (
    (sender-balance (default-to u0 (get balance (map-get? token-balances { owner: tx-sender }))))
    (recipient-balance (default-to u0 (get balance (map-get? token-balances { owner: recipient }))))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (not (is-eq tx-sender recipient)) ERR_INVALID_RECIPIENT)
    
    ;; Update balances
    (map-set token-balances
      { owner: tx-sender }
      { balance: (- sender-balance amount) })
    
    (map-set token-balances
      { owner: recipient }
      { balance: (+ recipient-balance amount) })
    
    ;; Record transfer history
    (let (
      (transfer-id (+ (var-get distribution-counter) u1))
    )
      (map-set transfer-history
        { transfer-id: transfer-id }
        {
          from: tx-sender,
          to: recipient,
          amount: amount,
          timestamp: current-time
        }))
    
    (ok amount)))

;; Burn tokens from sender's balance
(define-public (burn-tokens (amount uint))
  (let (
    (sender-balance (default-to u0 (get balance (map-get? token-balances { owner: tx-sender }))))
    (current-supply (var-get total-supply))
  )
    (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
    
    ;; Update sender balance and total supply
    (map-set token-balances
      { owner: tx-sender }
      { balance: (- sender-balance amount) })
    
    (var-set total-supply (- current-supply amount))
    
    (ok amount)))

;; Add revenue to the pool for distribution
(define-public (add-revenue (source-name (string-utf8 100)) (amount uint))
  (let (
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (source-id (+ (var-get distribution-counter) u1))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Add to revenue pool
    (var-set revenue-pool (+ (var-get revenue-pool) amount))
    
    ;; Record revenue source
    (map-set revenue-sources
      { source-id: source-id }
      {
        source-name: source-name,
        amount: amount,
        timestamp: current-time,
        processed: false
      })
    
    (ok amount)))

;; Distribute revenue to token holders
(define-public (distribute-revenue)
  (let (
    (current-supply (var-get total-supply))
    (revenue-amount (var-get revenue-pool))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (distribution-id (+ (var-get distribution-counter) u1))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (> current-supply u0) ERR_INVALID_AMOUNT)
    (asserts! (> revenue-amount u0) ERR_INVALID_AMOUNT)
    
    ;; Calculate per-token distribution amount
    (let (
      (per-token-amount (/ revenue-amount current-supply))
    )
      ;; Record distribution
      (map-set revenue-distributions
        { distribution-id: distribution-id }
        {
          total-amount: revenue-amount,
          per-token-amount: per-token-amount,
          distribution-time: current-time,
          claimed-amount: u0
        })
      
      ;; Update state
      (var-set distribution-counter distribution-id)
      (var-set last-distribution-time current-time)
      (var-set revenue-pool u0)
      
      (ok distribution-id))))

;; Claim revenue distribution for token holder
(define-public (claim-revenue (distribution-id uint))
  (let (
    (token-balance (default-to u0 (get balance (map-get? token-balances { owner: tx-sender }))))
    (distribution-data (unwrap! (map-get? revenue-distributions { distribution-id: distribution-id }) ERR_TOKEN_NOT_FOUND))
    (existing-claim (map-get? distribution-claims { holder: tx-sender, distribution-id: distribution-id }))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (> token-balance u0) ERR_NOT_TOKEN_OWNER)
    (asserts! (is-none existing-claim) ERR_ALREADY_MINTED)
    
    ;; Calculate claimable amount
    (let (
      (claimable-amount (* token-balance (get per-token-amount distribution-data)))
    )
      (asserts! (> claimable-amount u0) ERR_INVALID_AMOUNT)
      
      ;; Record claim
      (map-set distribution-claims
        { holder: tx-sender, distribution-id: distribution-id }
        {
          amount: claimable-amount,
          claimed: true,
          claim-time: current-time
        })
      
      ;; Update distribution claimed amount
      (map-set revenue-distributions
        { distribution-id: distribution-id }
        (merge distribution-data {
          claimed-amount: (+ (get claimed-amount distribution-data) claimable-amount)
        }))
      
      ;; Update token holder info
      (let (
        (holder-info (default-to { first-purchase-time: current-time, total-purchased: u0, total-claimed-revenue: u0, last-claim-time: u0 }
                                  (map-get? token-holders { holder: tx-sender })))
      )
        (map-set token-holders
          { holder: tx-sender }
          (merge holder-info {
            total-claimed-revenue: (+ (get total-claimed-revenue holder-info) claimable-amount),
            last-claim-time: current-time
          })))
      
      ;; Transfer STX to claimer
      (try! (as-contract (stx-transfer? claimable-amount tx-sender tx-sender)))
      
      (ok claimable-amount))))

;; Purchase tokens with STX
(define-public (purchase-tokens (amount uint))
  (let (
    (current-price (var-get token-price))
    (total-cost (* amount current-price))
    (current-balance (default-to u0 (get balance (map-get? token-balances { owner: tx-sender }))))
    (current-supply (var-get total-supply))
    (new-supply (+ current-supply amount))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= new-supply TOTAL_SUPPLY) ERR_INVALID_AMOUNT)
    
    ;; Transfer STX from buyer to contract
    (try! (stx-transfer? total-cost tx-sender (as-contract tx-sender)))
    
    ;; Update buyer balance
    (map-set token-balances
      { owner: tx-sender }
      { balance: (+ current-balance amount) })
    
    ;; Update total supply
    (var-set total-supply new-supply)
    (var-set tokens-minted (+ (var-get tokens-minted) amount))
    
    ;; Track token holder info
    (let (
      (holder-info (default-to { first-purchase-time: current-time, total-purchased: u0, total-claimed-revenue: u0, last-claim-time: u0 }
                                (map-get? token-holders { holder: tx-sender })))
    )
      (map-set token-holders
        { holder: tx-sender }
        (merge holder-info {
          total-purchased: (+ (get total-purchased holder-info) amount)
        })))
    
    (ok amount)))

;; Emergency pause contract (owner only)
(define-public (pause-contract (paused bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set contract-paused paused)
    (ok paused)))

;; read only functions

;; Get token balance for an account
(define-read-only (get-balance (owner principal))
  (default-to u0 (get balance (map-get? token-balances { owner: owner }))))

;; Get total token supply
(define-read-only (get-total-supply)
  (var-get total-supply))

;; Get token information
(define-read-only (get-token-info)
  {
    name: TOKEN_NAME,
    symbol: TOKEN_SYMBOL,
    decimals: TOKEN_DECIMALS,
    total-supply: (var-get total-supply),
    tokens-minted: (var-get tokens-minted),
    current-price: (var-get token-price)
  })

;; Calculate ownership percentage
(define-read-only (calculate-ownership-percentage (holder principal))
  (let (
    (holder-balance (get-balance holder))
    (total (var-get total-supply))
  )
    (if (> total u0)
      (/ (* holder-balance u10000) total) ;; Returns percentage with 2 decimal places
      u0)))

;; Get revenue pool information
(define-read-only (get-revenue-info)
  {
    revenue-pool: (var-get revenue-pool),
    last-distribution-time: (var-get last-distribution-time),
    distribution-counter: (var-get distribution-counter)
  })

;; Get distribution details
(define-read-only (get-distribution-details (distribution-id uint))
  (map-get? revenue-distributions { distribution-id: distribution-id }))

;; Get token holder information
(define-read-only (get-holder-info (holder principal))
  (map-get? token-holders { holder: holder }))

;; Check if revenue can be claimed
(define-read-only (can-claim-revenue (holder principal) (distribution-id uint))
  (let (
    (holder-balance (get-balance holder))
    (existing-claim (map-get? distribution-claims { holder: holder, distribution-id: distribution-id }))
    (distribution-exists (is-some (map-get? revenue-distributions { distribution-id: distribution-id })))
  )
    (and (> holder-balance u0) (is-none existing-claim) distribution-exists)))

;; Calculate claimable revenue amount
(define-read-only (calculate-claimable-revenue (holder principal) (distribution-id uint))
  (let (
    (holder-balance (get-balance holder))
    (distribution-data (map-get? revenue-distributions { distribution-id: distribution-id }))
  )
    (match distribution-data
      dist-data (* holder-balance (get per-token-amount dist-data))
      u0)))

;; Get contract status
(define-read-only (get-contract-status)
  {
    paused: (var-get contract-paused),
    owner: CONTRACT_OWNER,
    total-supply: (var-get total-supply),
    revenue-pool: (var-get revenue-pool)
  })

;; private functions

;; Helper to validate token amounts
(define-private (is-valid-amount (amount uint))
  (and (> amount u0) (<= amount TOTAL_SUPPLY)))

;; Helper to check if address is valid
(define-private (is-valid-principal (account principal))
  (not (is-eq account (as-contract tx-sender))))

