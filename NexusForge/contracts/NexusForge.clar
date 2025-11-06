;; NexusForge Smart Contract
;; Digital foundries where code architects forge innovative solutions and mint valuable STX blueprints

;; ===========================================
;; FORGE CONSTANTS
;; ===========================================

(define-constant master-architect tx-sender)
(define-constant err-architect-only (err u100))
(define-constant err-blueprint-not-found (err u101))
(define-constant err-already-forged (err u102))
(define-constant err-blueprint-expired (err u103))
(define-constant err-insufficient-energy (err u104))
(define-constant err-blueprint-not-compiled (err u105))
(define-constant err-invalid-blueprint (err u106))
(define-constant err-no-yield-to-harvest (err u107))
;; Constants for additional forge errors
(define-constant err-invalid-specification (err u400))
(define-constant err-invalid-solution (err u401))
(define-constant err-invalid-forge-time (err u402))
(define-constant err-empty-solution (err u403))
(define-constant err-already-compiled (err u404))
(define-constant err-solution-already-validated (err u405))
(define-constant err-invalid-energy-cost (err u406))
(define-constant err-insufficient-nexus-reserves (err u407))

;; ===========================================
;; NEXUSFORGE VARIABLES
;; ===========================================

(define-data-var next-blueprint-id uint u1)
(define-data-var energy-cost uint u1000000) ;; 1 STX energy cost in microSTX
(define-data-var nexus-reserves uint u0)

;; ===========================================
;; NEXUSFORGE MAPS
;; ===========================================

(define-map forge-blueprints 
  { blueprint-id: uint }
  {
    tech-specification: (string-ascii 200),
    optimal-solution: (string-ascii 100),
    architect-lead: principal,
    ignition-block: uint,
    compilation-block: uint,
    yield-pool: uint,
    active-forgers: uint,
    successful-builders: uint,
    is-compiled: bool,
    is-finalized: bool
  }
)

(define-map forger-solutions
  { blueprint-id: uint, forger: principal }
  { 
    solution-code: (string-ascii 100),
    forged-at: uint,
    is-successful: (optional bool),
    yield-harvested: bool
  }
)

(define-map nexus-masters
  { blueprint-id: uint }
  { 
    builders: (list 100 principal),
    yield-per-builder: uint
  }
)

(define-map forge-engineers
  { engineer: principal }
  {
    blueprints-attempted: uint,
    blueprints-completed: uint,
    total-yield: uint,
    build-streak: uint,
    peak-streak: uint
  }
)

;; ===========================================
;; NEXUSFORGE READ-ONLY FUNCTIONS
;; ===========================================

(define-read-only (get-forge-blueprint (blueprint-id uint))
  (map-get? forge-blueprints { blueprint-id: blueprint-id })
)

(define-read-only (get-blueprint-specs (blueprint-id uint))
  (match (get-forge-blueprint blueprint-id)
    blueprint-data (some {
      tech-specification: (get tech-specification blueprint-data),
      architect-lead: (get architect-lead blueprint-data),
      compilation-block: (get compilation-block blueprint-data),
      yield-pool: (get yield-pool blueprint-data),
      active-forgers: (get active-forgers blueprint-data),
      is-compiled: (get is-compiled blueprint-data)
    })
    none
  )
)

(define-read-only (get-forger-solution (blueprint-id uint) (forger principal))
  (map-get? forger-solutions { blueprint-id: blueprint-id, forger: forger })
)

(define-read-only (get-nexus-masters (blueprint-id uint))
  (map-get? nexus-masters { blueprint-id: blueprint-id })
)

(define-read-only (get-forge-engineer (engineer principal))
  (default-to 
    { blueprints-attempted: u0, blueprints-completed: u0, total-yield: u0, build-streak: u0, peak-streak: u0 }
    (map-get? forge-engineers { engineer: engineer })
  )
)

(define-read-only (get-current-blueprint-id)
  (- (var-get next-blueprint-id) u1)
)

(define-read-only (get-next-blueprint-id)
  (var-get next-blueprint-id)
)

(define-read-only (get-energy-cost)
  (var-get energy-cost)
)

(define-read-only (get-nexus-reserves)
  (stx-get-balance (as-contract tx-sender))
)

(define-read-only (is-blueprint-active (blueprint-id uint))
  (match (get-forge-blueprint blueprint-id)
    blueprint-data (and 
      (>= block-height (get ignition-block blueprint-data))
      (< block-height (get compilation-block blueprint-data))
      (not (get is-compiled blueprint-data))
    )
    false
  )
)

(define-read-only (can-harvest-yield (blueprint-id uint) (forger principal))
  (match (get-forger-solution blueprint-id forger)
    solution-data (and
      (is-some (get is-successful solution-data))
      (is-eq (unwrap-panic (get is-successful solution-data)) true)
      (not (get yield-harvested solution-data))
    )
    false
  )
)

;; ===========================================
;; NEXUSFORGE PRIVATE FUNCTIONS
;; ===========================================

(define-private (update-forge-engineer (engineer principal) (successful bool) (yield uint))
  (let ((current-record (get-forge-engineer engineer)))
    (let ((new-streak (if successful (+ (get build-streak current-record) u1) u0)))
      (map-set forge-engineers
        { engineer: engineer }
        {
          blueprints-attempted: (+ (get blueprints-attempted current-record) u1),
          blueprints-completed: (if successful (+ (get blueprints-completed current-record) u1) (get blueprints-completed current-record)),
          total-yield: (+ (get total-yield current-record) yield),
          build-streak: new-streak,
          peak-streak: (if (> new-streak (get peak-streak current-record)) 
                         new-streak 
                         (get peak-streak current-record))
        }
      )
    )
  )
)

(define-private (calculate-nexus-masters (blueprint-id uint))
  (match (get-forge-blueprint blueprint-id)
    blueprint-data (begin
      (map-set forge-blueprints
        { blueprint-id: blueprint-id }
        (merge blueprint-data { is-finalized: true })
      )
      true
    )
    false
  )
)

(define-private (solution-matches (sol1 (string-ascii 100)) (sol2 (string-ascii 100)))
  (is-eq sol1 sol2)
)

;; ===========================================
;; NEXUSFORGE PUBLIC FUNCTIONS
;; ===========================================

(define-public (create-forge-blueprint (tech-specification (string-ascii 200)) (optimal-solution (string-ascii 100)) (forge-duration-blocks uint))
  (let ((blueprint-id (var-get next-blueprint-id)))
    (asserts! (> forge-duration-blocks u0) err-invalid-forge-time)
    (asserts! (> (len tech-specification) u0) err-invalid-specification)
    (asserts! (> (len optimal-solution) u0) err-invalid-solution)
    
    ;; Architect lead pays initial energy
    (try! (stx-transfer? (var-get energy-cost) tx-sender (as-contract tx-sender)))
    
    ;; Create the forge blueprint
    (map-set forge-blueprints
      { blueprint-id: blueprint-id }
      {
        tech-specification: tech-specification,
        optimal-solution: optimal-solution,
        architect-lead: tx-sender,
        ignition-block: block-height,
        compilation-block: (+ block-height forge-duration-blocks),
        yield-pool: (var-get energy-cost),
        active-forgers: u0,
        successful-builders: u0,
        is-compiled: false,
        is-finalized: false
      }
    )
    
    ;; Increment blueprint counter
    (var-set next-blueprint-id (+ blueprint-id u1))
    
    (ok blueprint-id)
  )
)

(define-public (initiate-forge-work (blueprint-id uint) (solution-code (string-ascii 100)))
  (let ((blueprint-data (unwrap! (get-forge-blueprint blueprint-id) err-blueprint-not-found)))
    ;; Validate blueprint is active
    (asserts! (is-blueprint-active blueprint-id) err-blueprint-expired)
    (asserts! (is-none (get-forger-solution blueprint-id tx-sender)) err-already-forged)
    (asserts! (> (len solution-code) u0) err-empty-solution)
    
    ;; Forger pays energy cost
    (try! (stx-transfer? (var-get energy-cost) tx-sender (as-contract tx-sender)))
    
    ;; Update blueprint yield pool and forger count
    (map-set forge-blueprints
      { blueprint-id: blueprint-id }
      (merge blueprint-data { 
        yield-pool: (+ (get yield-pool blueprint-data) (var-get energy-cost)),
        active-forgers: (+ (get active-forgers blueprint-data) u1)
      })
    )
    
    ;; Record forger's solution
    (map-set forger-solutions
      { blueprint-id: blueprint-id, forger: tx-sender }
      { 
        solution-code: solution-code, 
        forged-at: block-height,
        is-successful: none,
        yield-harvested: false
      }
    )
    
    (ok true)
  )
)

(define-public (compile-forge-blueprint (blueprint-id uint))
  (let ((blueprint-data (unwrap! (get-forge-blueprint blueprint-id) err-blueprint-not-found)))
    (asserts! (>= block-height (get compilation-block blueprint-data)) err-blueprint-not-compiled)
    (asserts! (not (get is-compiled blueprint-data)) err-blueprint-expired)
    
    ;; Mark forge blueprint as compiled
    (map-set forge-blueprints
      { blueprint-id: blueprint-id }
      (merge blueprint-data { is-compiled: true })
    )
    
    ;; Calculate nexus masters
    (calculate-nexus-masters blueprint-id)
    
    (ok true)
  )
)

(define-public (finalize-forge-blueprint (blueprint-id uint))
  (let ((blueprint-data (unwrap! (get-forge-blueprint blueprint-id) err-blueprint-not-found)))
    (asserts! (get is-compiled blueprint-data) err-blueprint-not-compiled)
    (asserts! (not (get is-finalized blueprint-data)) err-already-compiled)
    
    (map-set forge-blueprints
      { blueprint-id: blueprint-id }
      (merge blueprint-data { is-finalized: true })
    )
    
    (ok true)
  )
)

(define-public (validate-forge-solution (blueprint-id uint) (forger principal))
  (let (
    (blueprint-data (unwrap! (get-forge-blueprint blueprint-id) err-blueprint-not-found))
    (solution-data (unwrap! (get-forger-solution blueprint-id forger) err-blueprint-not-found))
  )
    (asserts! (get is-compiled blueprint-data) err-blueprint-not-compiled)
    (asserts! (is-none (get is-successful solution-data)) err-solution-already-validated)
    
    ;; Validate if solution is successful
    (let ((is-successful (solution-matches (get solution-code solution-data) (get optimal-solution blueprint-data))))
      ;; Update solution record with success status
      (map-set forger-solutions
        { blueprint-id: blueprint-id, forger: forger }
        (merge solution-data { is-successful: (some is-successful) })
      )
      
      ;; Update forge engineer record
      (update-forge-engineer forger is-successful u0)
      
      (ok is-successful)
    )
  )
)

(define-public (harvest-forge-yield (blueprint-id uint))
  (let (
    (blueprint-data (unwrap! (get-forge-blueprint blueprint-id) err-blueprint-not-found))
    (solution-data (unwrap! (get-forger-solution blueprint-id tx-sender) err-blueprint-not-found))
  )
    (asserts! (get is-finalized blueprint-data) err-blueprint-not-compiled)
    (asserts! (can-harvest-yield blueprint-id tx-sender) err-no-yield-to-harvest)
    
    ;; Calculate yield amount
    (let (
      (total-yield (get yield-pool blueprint-data))
      (forgers (get active-forgers blueprint-data))
      (yield-amount (if (> forgers u0) (/ total-yield u2) u0))
    )
      
      ;; Transfer yield to successful builder
      (try! (as-contract (stx-transfer? yield-amount tx-sender tx-sender)))
      
      ;; Mark yield as harvested
      (map-set forger-solutions
        { blueprint-id: blueprint-id, forger: tx-sender }
        (merge solution-data { yield-harvested: true })
      )
      
      ;; Update forge engineer record with yield
      (let ((current-record (get-forge-engineer tx-sender)))
        (map-set forge-engineers
          { engineer: tx-sender }
          (merge current-record { 
            total-yield: (+ (get total-yield current-record) yield-amount) 
          })
        )
      )
      
      (ok yield-amount)
    )
  )
)

;; ===========================================
;; NEXUSFORGE ARCHITECT FUNCTIONS
;; ===========================================

(define-public (set-nexus-energy-cost (new-cost uint))
  (begin
    (asserts! (is-eq tx-sender master-architect) err-architect-only)
    (asserts! (> new-cost u0) err-invalid-energy-cost)
    (var-set energy-cost new-cost)
    (ok true)
  )
)

(define-public (emergency-compile-blueprint (blueprint-id uint))
  (begin
    (asserts! (is-eq tx-sender master-architect) err-architect-only)
    (asserts! (> blueprint-id u0) err-invalid-blueprint)
    (asserts! (< blueprint-id (var-get next-blueprint-id)) err-blueprint-not-found)
    (let ((blueprint-data (unwrap! (get-forge-blueprint blueprint-id) err-blueprint-not-found)))
      (begin
        (map-set forge-blueprints
          { blueprint-id: blueprint-id }
          (merge blueprint-data { is-compiled: true, is-finalized: true })
        )
        (ok true)
      )
    )
  )
)

(define-public (withdraw-nexus-reserves (amount uint))
  (begin
    (asserts! (is-eq tx-sender master-architect) err-architect-only)
    (let ((current-reserves (stx-get-balance (as-contract tx-sender))))
      (asserts! (<= amount current-reserves) err-insufficient-nexus-reserves)
      (try! (as-contract (stx-transfer? amount tx-sender master-architect)))
      (ok amount)
    )
  )
)