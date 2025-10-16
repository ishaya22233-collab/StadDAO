;; stadium-governance
;; Smart contract for managing stadium governance with token-weighted voting

;; constants
(define-constant CONTRACT_ADMIN tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u201))
(define-constant ERR_VOTING_ENDED (err u202))
(define-constant ERR_VOTING_NOT_ENDED (err u203))
(define-constant ERR_ALREADY_VOTED (err u204))
(define-constant ERR_INSUFFICIENT_TOKENS (err u205))
(define-constant ERR_PROPOSAL_EXECUTED (err u206))
(define-constant ERR_QUORUM_NOT_MET (err u207))
(define-constant ERR_INVALID_PROPOSAL_TYPE (err u208))
(define-constant ERR_INVALID_DURATION (err u209))
(define-constant PROPOSAL_TYPE_STADIUM_IMPROVEMENT u1)
(define-constant PROPOSAL_TYPE_OPERATIONAL_CHANGE u2)
(define-constant PROPOSAL_TYPE_FINANCIAL_DECISION u3)
(define-constant PROPOSAL_TYPE_PARTNERSHIP u4)
(define-constant PROPOSAL_TYPE_COMMUNITY_INITIATIVE u5)
(define-constant MIN_PROPOSAL_TOKENS u1000) ;; Minimum tokens needed to create proposal
(define-constant MIN_VOTING_PERIOD u604800) ;; 7 days in seconds
(define-constant MAX_VOTING_PERIOD u2592000) ;; 30 days in seconds
(define-constant QUORUM_PERCENTAGE u2500) ;; 25% in basis points
(define-constant APPROVAL_PERCENTAGE u5100) ;; 51% in basis points

;; data vars
(define-data-var next-proposal-id uint u1)
(define-data-var total-proposals uint u0)
(define-data-var active-proposals uint u0)
(define-data-var voting-period-duration uint MIN_VOTING_PERIOD)
(define-data-var proposal-deposit uint u10000000) ;; 10 STX deposit in microSTX
(define-data-var governance-paused bool false)

;; data maps
;; Governance proposals
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-utf8 200),
    description: (string-utf8 1000),
    proposal-type: uint,
    voting-start: uint,
    voting-end: uint,
    votes-for: uint,
    votes-against: uint,
    votes-abstain: uint,
    total-voting-power: uint,
    executed: bool,
    execution-time: (optional uint),
    deposit-paid: uint
  })

;; Individual votes on proposals
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote-choice: uint, ;; 1=for, 2=against, 3=abstain
    voting-power: uint,
    vote-time: uint
  })

;; Voter participation tracking
(define-map voter-stats
  { voter: principal }
  {
    total-votes-cast: uint,
    total-voting-power-used: uint,
    last-vote-time: uint,
    proposals-created: uint
  })

;; Proposal execution data
(define-map proposal-execution
  { proposal-id: uint }
  {
    execution-data: (string-utf8 500),
    executor: principal,
    execution-success: bool,
    execution-notes: (string-utf8 500)
  })

;; Stadium committee members (for special proposals)
(define-map committee-members
  { member: principal }
  {
    is-active: bool,
    appointed-by: principal,
    appointment-time: uint,
    specialization: (string-utf8 100)
  })

;; Proposal categories and their requirements
(define-map proposal-categories
  { category-type: uint }
  {
    name: (string-utf8 100),
    min-tokens-required: uint,
    special-approval-needed: bool,
    committee-review-required: bool
  })

;; Delegation system for voting power
(define-map delegations
  { delegator: principal, delegate: principal }
  {
    voting-power-delegated: uint,
    delegation-time: uint,
    active: bool
  })

;; public functions

;; Create a new governance proposal
(define-public (create-proposal 
  (title (string-utf8 200))
  (description (string-utf8 1000))
  (proposal-type uint)
  (voting-duration uint))
  (let (
    (proposal-id (var-get next-proposal-id))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (voting-end (+ current-time voting-duration))
    (deposit-amount (var-get proposal-deposit))
  )
    (asserts! (not (var-get governance-paused)) ERR_NOT_AUTHORIZED)
    (asserts! (>= voting-duration MIN_VOTING_PERIOD) ERR_INVALID_DURATION)
    (asserts! (<= voting-duration MAX_VOTING_PERIOD) ERR_INVALID_DURATION)
    (asserts! (and (>= proposal-type u1) (<= proposal-type u5)) ERR_INVALID_PROPOSAL_TYPE)
    
    ;; Check minimum token requirement (simulated - would integrate with token contract)
    ;; For this implementation, we assume the caller has sufficient tokens
    
    ;; Pay proposal deposit
    (try! (stx-transfer? deposit-amount tx-sender (as-contract tx-sender)))
    
    ;; Create the proposal
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: tx-sender,
        title: title,
        description: description,
        proposal-type: proposal-type,
        voting-start: current-time,
        voting-end: voting-end,
        votes-for: u0,
        votes-against: u0,
        votes-abstain: u0,
        total-voting-power: u0,
        executed: false,
        execution-time: none,
        deposit-paid: deposit-amount
      })
    
    ;; Update proposer stats
    (let (
      (proposer-stats (default-to { total-votes-cast: u0, total-voting-power-used: u0, last-vote-time: u0, proposals-created: u0 }
                                   (map-get? voter-stats { voter: tx-sender })))
    )
      (map-set voter-stats
        { voter: tx-sender }
        (merge proposer-stats {
          proposals-created: (+ (get proposals-created proposer-stats) u1)
        })))
    
    ;; Update counters
    (var-set next-proposal-id (+ proposal-id u1))
    (var-set total-proposals (+ (var-get total-proposals) u1))
    (var-set active-proposals (+ (var-get active-proposals) u1))
    
    (ok proposal-id)))

;; Cast a vote on a proposal
(define-public (cast-vote (proposal-id uint) (vote-choice uint) (voting-power uint))
  (let (
    (proposal-data (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (existing-vote (map-get? votes { proposal-id: proposal-id, voter: tx-sender }))
  )
    (asserts! (not (var-get governance-paused)) ERR_NOT_AUTHORIZED)
    (asserts! (<= current-time (get voting-end proposal-data)) ERR_VOTING_ENDED)
    (asserts! (is-none existing-vote) ERR_ALREADY_VOTED)
    (asserts! (and (>= vote-choice u1) (<= vote-choice u3)) ERR_INVALID_PROPOSAL_TYPE)
    (asserts! (> voting-power u0) ERR_INSUFFICIENT_TOKENS)
    
    ;; Record the vote
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      {
        vote-choice: vote-choice,
        voting-power: voting-power,
        vote-time: current-time
      })
    
    ;; Update proposal vote counts
    (let (
      (updated-proposal
        (if (is-eq vote-choice u1)
          (merge proposal-data { votes-for: (+ (get votes-for proposal-data) voting-power) })
          (if (is-eq vote-choice u2)
            (merge proposal-data { votes-against: (+ (get votes-against proposal-data) voting-power) })
            (merge proposal-data { votes-abstain: (+ (get votes-abstain proposal-data) voting-power) }))))
    )
      (map-set proposals
        { proposal-id: proposal-id }
        (merge updated-proposal {
          total-voting-power: (+ (get total-voting-power updated-proposal) voting-power)
        })))
    
    ;; Update voter stats
    (let (
      (voter-data (default-to { total-votes-cast: u0, total-voting-power-used: u0, last-vote-time: u0, proposals-created: u0 }
                               (map-get? voter-stats { voter: tx-sender })))
    )
      (map-set voter-stats
        { voter: tx-sender }
        (merge voter-data {
          total-votes-cast: (+ (get total-votes-cast voter-data) u1),
          total-voting-power-used: (+ (get total-voting-power-used voter-data) voting-power),
          last-vote-time: current-time
        })))
    
    (ok vote-choice)))

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint) (execution-data (string-utf8 500)))
  (let (
    (proposal-data (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (> current-time (get voting-end proposal-data)) ERR_VOTING_NOT_ENDED)
    (asserts! (not (get executed proposal-data)) ERR_PROPOSAL_EXECUTED)
    
    ;; Check if proposal passed
    (let (
      (total-votes (+ (+ (get votes-for proposal-data) (get votes-against proposal-data)) (get votes-abstain proposal-data)))
      (quorum-required (/ (* (get-total-token-supply) QUORUM_PERCENTAGE) u10000))
      (approval-required (/ (* total-votes APPROVAL_PERCENTAGE) u10000))
    )
      (asserts! (>= total-votes quorum-required) ERR_QUORUM_NOT_MET)
      (asserts! (>= (get votes-for proposal-data) approval-required) ERR_NOT_AUTHORIZED)
      
      ;; Mark as executed
      (map-set proposals
        { proposal-id: proposal-id }
        (merge proposal-data {
          executed: true,
          execution-time: (some current-time)
        }))
      
      ;; Record execution details
      (map-set proposal-execution
        { proposal-id: proposal-id }
        {
          execution-data: execution-data,
          executor: tx-sender,
          execution-success: true,
          execution-notes: execution-data
        })
      
      ;; Return deposit to proposer
      (try! (as-contract (stx-transfer? (get deposit-paid proposal-data) tx-sender (get proposer proposal-data))))
      
      ;; Update active proposals count
      (var-set active-proposals (- (var-get active-proposals) u1))
      
      (ok proposal-id))))

;; Delegate voting power to another address
(define-public (delegate-voting-power (delegate principal) (voting-power uint))
  (let (
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (existing-delegation (map-get? delegations { delegator: tx-sender, delegate: delegate }))
  )
    (asserts! (not (is-eq tx-sender delegate)) ERR_NOT_AUTHORIZED)
    (asserts! (> voting-power u0) ERR_INSUFFICIENT_TOKENS)
    (asserts! (is-none existing-delegation) ERR_ALREADY_VOTED)
    
    ;; Record delegation
    (map-set delegations
      { delegator: tx-sender, delegate: delegate }
      {
        voting-power-delegated: voting-power,
        delegation-time: current-time,
        active: true
      })
    
    (ok voting-power)))

;; Revoke voting power delegation
(define-public (revoke-delegation (delegate principal))
  (let (
    (delegation-data (unwrap! (map-get? delegations { delegator: tx-sender, delegate: delegate }) ERR_PROPOSAL_NOT_FOUND))
  )
    (asserts! (get active delegation-data) ERR_NOT_AUTHORIZED)
    
    ;; Deactivate delegation
    (map-set delegations
      { delegator: tx-sender, delegate: delegate }
      (merge delegation-data { active: false }))
    
    (ok (get voting-power-delegated delegation-data))))

;; Add committee member (admin only)
(define-public (add-committee-member (member principal) (specialization (string-utf8 100)))
  (let (
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-eq tx-sender CONTRACT_ADMIN) ERR_NOT_AUTHORIZED)
    
    (map-set committee-members
      { member: member }
      {
        is-active: true,
        appointed-by: tx-sender,
        appointment-time: current-time,
        specialization: specialization
      })
    
    (ok true)))

;; Emergency pause governance (admin only)
(define-public (pause-governance (paused bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_ADMIN) ERR_NOT_AUTHORIZED)
    (var-set governance-paused paused)
    (ok paused)))

;; Update governance parameters (admin only)
(define-public (update-voting-period (new-duration uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_ADMIN) ERR_NOT_AUTHORIZED)
    (asserts! (>= new-duration MIN_VOTING_PERIOD) ERR_INVALID_DURATION)
    (asserts! (<= new-duration MAX_VOTING_PERIOD) ERR_INVALID_DURATION)
    (var-set voting-period-duration new-duration)
    (ok new-duration)))

;; read only functions

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id }))

;; Get vote details
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter }))

;; Get voter statistics
(define-read-only (get-voter-stats (voter principal))
  (map-get? voter-stats { voter: voter }))

;; Check if proposal has passed
(define-read-only (has-proposal-passed (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal-data
    (let (
      (total-votes (+ (+ (get votes-for proposal-data) (get votes-against proposal-data)) (get votes-abstain proposal-data)))
      (quorum-required (/ (* (get-total-token-supply) QUORUM_PERCENTAGE) u10000))
      (approval-required (/ (* total-votes APPROVAL_PERCENTAGE) u10000))
    )
      (and 
        (>= total-votes quorum-required)
        (>= (get votes-for proposal-data) approval-required)))
    false))

;; Get proposal voting results
(define-read-only (get-voting-results (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal-data
    {
      votes-for: (get votes-for proposal-data),
      votes-against: (get votes-against proposal-data),
      votes-abstain: (get votes-abstain proposal-data),
      total-voting-power: (get total-voting-power proposal-data),
      quorum-met: (>= (get total-voting-power proposal-data) (/ (* (get-total-token-supply) QUORUM_PERCENTAGE) u10000)),
      proposal-passed: (has-proposal-passed proposal-id)
    }
    { votes-for: u0, votes-against: u0, votes-abstain: u0, total-voting-power: u0, quorum-met: false, proposal-passed: false }))

;; Check if voting is still active
(define-read-only (is-voting-active (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal-data
    (let (
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
      (and 
        (<= current-time (get voting-end proposal-data))
        (not (get executed proposal-data))))
    false))

;; Get governance statistics
(define-read-only (get-governance-stats)
  {
    total-proposals: (var-get total-proposals),
    active-proposals: (var-get active-proposals),
    voting-period-duration: (var-get voting-period-duration),
    proposal-deposit: (var-get proposal-deposit),
    governance-paused: (var-get governance-paused)
  })

;; Get committee member info
(define-read-only (get-committee-member (member principal))
  (map-get? committee-members { member: member }))

;; Get delegation info
(define-read-only (get-delegation (delegator principal) (delegate principal))
  (map-get? delegations { delegator: delegator, delegate: delegate }))

;; Check voting power for address (including delegated power)
(define-read-only (get-voting-power (voter principal))
  ;; This would integrate with the token contract in a real implementation
  ;; For now, we return a simulated value
  u1000)

;; Get execution details
(define-read-only (get-execution-details (proposal-id uint))
  (map-get? proposal-execution { proposal-id: proposal-id }))

;; private functions

;; Helper to get total token supply (simulated)
(define-private (get-total-token-supply)
  ;; This would integrate with the token contract
  ;; For now, return a simulated supply
  u100000000)

;; Helper to validate proposal type
(define-private (is-valid-proposal-type (proposal-type uint))
  (and (>= proposal-type u1) (<= proposal-type u5)))

;; Helper to check if user has sufficient tokens (simulated)
(define-private (has-sufficient-tokens (user principal) (required uint))
  ;; This would integrate with the token contract
  ;; For now, assume all users have sufficient tokens
  true)

