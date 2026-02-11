;; Blockchain-AI Oracle System
;; A decentralized oracle system for feeding trusted AI insights to smart contracts

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u1))
(define-constant ERR_ORACLE_NOT_FOUND (err u2))
(define-constant ERR_INVALID_CONFIDENCE (err u3))
(define-constant ERR_INSIGHT_NOT_FOUND (err u4))
(define-constant ERR_INSUFFICIENT_STAKE (err u5))
(define-constant ERR_ALREADY_REGISTERED (err u6))
(define-constant ERR_INVALID_INPUT (err u7))
(define-constant ERR_ORACLE_SUSPENDED (err u8))

;; Minimum stake required to become an oracle (in micro-STX)
(define-constant MIN_ORACLE_STAKE u1000000)

;; Maximum confidence score
(define-constant MAX_CONFIDENCE u100)

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Oracle registry - stores information about registered AI oracle providers
(define-map oracles 
  principal 
  {
    name: (string-ascii 64),
    description: (string-ascii 256),
    stake-amount: uint,
    reputation-score: uint,
    total-submissions: uint,
    accurate-submissions: uint,
    registration-block: uint,
    is-active: bool
  }
)

;; AI insights storage - stores AI-generated insights and predictions
(define-map ai-insights
  {topic: (string-ascii 64), oracle: principal, insight-id: uint}
  {
    content: (string-ascii 512),
    confidence-score: uint,
    insight-type: (string-ascii 32),
    submission-block: uint,
    submission-time: uint,
    validated: bool,
    accuracy-score: (optional uint)
  }
)

;; Latest insight tracking for each topic
(define-map latest-insights
  (string-ascii 64)
  {oracle: principal, insight-id: uint, block-height: uint}
)

;; Insight counter for each oracle
(define-map oracle-insight-counters
  principal
  uint
)

;; Validation records for tracking accuracy over time
(define-map validation-records
  {oracle: principal, validation-id: uint}
  {
    topic: (string-ascii 64),
    predicted-outcome: (string-ascii 512),
    actual-outcome: (string-ascii 256),
    was-accurate: bool,
    validation-block: uint,
    reward-amount: uint
  }
)

;; Validation counter for each oracle
(define-map oracle-validation-counters
  principal
  uint
)

;; Total system statistics
(define-data-var total-oracles uint u0)
(define-data-var total-insights uint u0)
(define-data-var total-validations uint u0)

;; Economic variables
(define-data-var total-stake-pool uint u0)
(define-data-var reward-pool uint u0)

;; Helper function to get next insight ID for an oracle
(define-private (get-next-insight-id (oracle principal))
  (let ((current-count (default-to u0 (map-get? oracle-insight-counters oracle))))
    (map-set oracle-insight-counters oracle (+ current-count u1))
    (+ current-count u1)
  )
)

;; Helper function to get next validation ID for an oracle
(define-private (get-next-validation-id (oracle principal))
  (let ((current-count (default-to u0 (map-get? oracle-validation-counters oracle))))
    (map-set oracle-validation-counters oracle (+ current-count u1))
    (+ current-count u1)
  )
)

;; Helper function to calculate reputation score based on accuracy
(define-private (calculate-reputation (accurate uint) (total uint))
  (if (is-eq total u0)
    u50  ;; Default starting reputation
    (/ (* accurate u100) total)
  )
)

;; Public function: Register as an AI oracle provider
(define-public (register-oracle (name (string-ascii 64)) (description (string-ascii 256)))
  (let ((stake-amount (stx-get-balance tx-sender)))
    (if (>= stake-amount MIN_ORACLE_STAKE)
      (if (is-none (map-get? oracles tx-sender))
        (begin
          (try! (stx-transfer? MIN_ORACLE_STAKE tx-sender (as-contract tx-sender)))
          (map-set oracles tx-sender {
            name: name,
            description: description,
            stake-amount: MIN_ORACLE_STAKE,
            reputation-score: u50,
            total-submissions: u0,
            accurate-submissions: u0,
            registration-block: burn-block-height,
            is-active: true
          })
          (var-set total-oracles (+ (var-get total-oracles) u1))
          (var-set total-stake-pool (+ (var-get total-stake-pool) MIN_ORACLE_STAKE))
          (ok true)
        )
        ERR_ALREADY_REGISTERED
      )
      ERR_INSUFFICIENT_STAKE
    )
  )
)

;; Public function: Submit AI insight/prediction
(define-public (submit-insight 
  (topic (string-ascii 64)) 
  (content (string-ascii 512)) 
  (confidence-score uint) 
  (insight-type (string-ascii 32)))
  (let (
    (oracle-info (unwrap! (map-get? oracles tx-sender) ERR_ORACLE_NOT_FOUND))
    (insight-id (get-next-insight-id tx-sender))
  )
    (if (get is-active oracle-info)
      (if (<= confidence-score MAX_CONFIDENCE)
        (begin
          (map-set ai-insights 
            {topic: topic, oracle: tx-sender, insight-id: insight-id}
            {
              content: content,
              confidence-score: confidence-score,
              insight-type: insight-type,
              submission-block: burn-block-height,
              submission-time: burn-block-height,
              validated: false,
              accuracy-score: none
            }
          )
          (map-set latest-insights topic {
            oracle: tx-sender,
            insight-id: insight-id,
            block-height: burn-block-height
          })
          (map-set oracles tx-sender 
            (merge oracle-info {total-submissions: (+ (get total-submissions oracle-info) u1)})
          )
          (var-set total-insights (+ (var-get total-insights) u1))
          (ok insight-id)
        )
        ERR_INVALID_CONFIDENCE
      )
      ERR_ORACLE_SUSPENDED
    )
  )
)

;; Public function: Validate an AI insight (contract owner only)
(define-public (validate-insight 
  (topic (string-ascii 64)) 
  (oracle principal) 
  (insight-id uint) 
  (actual-outcome (string-ascii 256)) 
  (was-accurate bool))
  (if (is-eq tx-sender (var-get contract-owner))
    (let (
      (insight-key {topic: topic, oracle: oracle, insight-id: insight-id})
      (insight-data (unwrap! (map-get? ai-insights insight-key) ERR_INSIGHT_NOT_FOUND))
      (oracle-info (unwrap! (map-get? oracles oracle) ERR_ORACLE_NOT_FOUND))
      (validation-id (get-next-validation-id oracle))
      (accuracy-score (if was-accurate (get confidence-score insight-data) u0))
      (reward-amount (if was-accurate (* (get confidence-score insight-data) u100) u0))
    )
      (begin
        ;; Update insight with validation results
        (map-set ai-insights insight-key
          (merge insight-data {
            validated: true,
            accuracy-score: (some accuracy-score)
          })
        )
        
        ;; Record validation
        (map-set validation-records 
          {oracle: oracle, validation-id: validation-id}
          {
            topic: topic,
            predicted-outcome: (get content insight-data),
            actual-outcome: actual-outcome,
            was-accurate: was-accurate,
            validation-block: burn-block-height,
            reward-amount: reward-amount
          }
        )
        
        ;; Update oracle statistics
        (let ((new-accurate (if was-accurate 
                               (+ (get accurate-submissions oracle-info) u1) 
                               (get accurate-submissions oracle-info)))
              (new-total (get total-submissions oracle-info))
              (new-reputation (calculate-reputation new-accurate new-total)))
          (map-set oracles oracle 
            (merge oracle-info {
              accurate-submissions: new-accurate,
              reputation-score: new-reputation
            })
          )
        )
        
        ;; Distribute reward if accurate
        (if was-accurate
          (begin
            (try! (as-contract (stx-transfer? reward-amount tx-sender oracle)))
            (var-set reward-pool (- (var-get reward-pool) reward-amount))
          )
          true
        )
        
        (var-set total-validations (+ (var-get total-validations) u1))
        (ok validation-id)
      )
    )
    ERR_NOT_AUTHORIZED
  )
)

;; Public function: Add funds to reward pool (anyone can contribute)
(define-public (fund-reward-pool (amount uint))
  (begin
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set reward-pool (+ (var-get reward-pool) amount))
    (ok true)
  )
)

;; Read-only function: Get oracle information
(define-read-only (get-oracle-info (oracle principal))
  (map-get? oracles oracle)
)

;; Read-only function: Get specific AI insight
(define-read-only (get-insight (topic (string-ascii 64)) (oracle principal) (insight-id uint))
  (map-get? ai-insights {topic: topic, oracle: oracle, insight-id: insight-id})
)

;; Read-only function: Get latest insight for a topic
(define-read-only (get-latest-insight (topic (string-ascii 64)))
  (match (map-get? latest-insights topic)
    latest-info 
      (map-get? ai-insights {
        topic: topic, 
        oracle: (get oracle latest-info), 
        insight-id: (get insight-id latest-info)
      })
    none
  )
)

;; Read-only function: Get validation record
(define-read-only (get-validation-record (oracle principal) (validation-id uint))
  (map-get? validation-records {oracle: oracle, validation-id: validation-id})
)

;; Read-only function: Get system statistics
(define-read-only (get-system-stats)
  {
    total-oracles: (var-get total-oracles),
    total-insights: (var-get total-insights),
    total-validations: (var-get total-validations),
    total-stake-pool: (var-get total-stake-pool),
    reward-pool: (var-get reward-pool)
  }
)

;; Read-only function: Get oracle's insight count
(define-read-only (get-oracle-insight-count (oracle principal))
  (default-to u0 (map-get? oracle-insight-counters oracle))
)

;; Public function: Suspend oracle (contract owner only)
(define-public (suspend-oracle (oracle principal))
  (if (is-eq tx-sender (var-get contract-owner))
    (match (map-get? oracles oracle)
      oracle-info
        (begin
          (map-set oracles oracle (merge oracle-info {is-active: false}))
          (ok true)
        )
      ERR_ORACLE_NOT_FOUND
    )
    ERR_NOT_AUTHORIZED
  )
)

;; Public function: Reactivate oracle (contract owner only)
(define-public (reactivate-oracle (oracle principal))
  (if (is-eq tx-sender (var-get contract-owner))
    (match (map-get? oracles oracle)
      oracle-info
        (begin
          (map-set oracles oracle (merge oracle-info {is-active: true}))
          (ok true)
        )
      ERR_ORACLE_NOT_FOUND
    )
    ERR_NOT_AUTHORIZED
  )
)

;; Public function: Update contract owner (current owner only)
(define-public (update-contract-owner (new-owner principal))
  (if (is-eq tx-sender (var-get contract-owner))
    (begin
      (var-set contract-owner new-owner)
      (ok true)
    )
    ERR_NOT_AUTHORIZED
  )
)

;; Read-only function: Get contract owner
(define-read-only (get-contract-owner)
  (var-get contract-owner)
)

;; title: oracle-ai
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

