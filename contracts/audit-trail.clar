;; Audit Trail Contract
;; Maintains immutable audit logs for regulatory compliance

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u500))
(define-constant ERR-INVALID-INPUT (err u501))
(define-constant ERR-LOG-NOT-FOUND (err u502))

;; Data Variables
(define-data-var next-log-id uint u1)
(define-data-var next-batch-id uint u1)

;; Data Maps
(define-map audit-logs
  { log-id: uint }
  {
    timestamp: uint,
    action-type: (string-ascii 50),
    entity-type: (string-ascii 50),
    entity-id: uint,
    actor: principal,
    description: (string-ascii 500),
    metadata: (string-ascii 1000),
    batch-id: uint,
    verified: bool
  }
)

(define-map audit-batches
  { batch-id: uint }
  {
    batch-date: uint,
    log-count: uint,
    batch-hash: (string-ascii 64),
    verified-by: principal,
    verification-date: uint
  }
)

(define-map entity-audit-trail
  { entity-type: (string-ascii 50), entity-id: uint }
  {
    first-log-id: uint,
    last-log-id: uint,
    total-logs: uint,
    last-updated: uint
  }
)

(define-map fraud-alerts
  { alert-id: uint }
  {
    professional-id: uint,
    alert-type: (string-ascii 50),
    description: (string-ascii 500),
    severity: (string-ascii 20),
    created-date: uint,
    investigated: bool,
    resolution: (string-ascii 500)
  }
)

;; Read-only functions
(define-read-only (get-audit-log (log-id uint))
  (map-get? audit-logs { log-id: log-id })
)

(define-read-only (get-audit-batch (batch-id uint))
  (map-get? audit-batches { batch-id: batch-id })
)

(define-read-only (get-entity-audit-summary (entity-type (string-ascii 50)) (entity-id uint))
  (map-get? entity-audit-trail { entity-type: entity-type, entity-id: entity-id })
)

(define-read-only (get-next-log-id)
  (var-get next-log-id)
)

(define-read-only (verify-audit-integrity (log-id uint))
  (let
    (
      (log (map-get? audit-logs { log-id: log-id }))
    )
    (match log
      log-data (ok {
        log-id: log-id,
        verified: (get verified log-data),
        timestamp: (get timestamp log-data),
        actor: (get actor log-data)
      })
      ERR-LOG-NOT-FOUND
    )
  )
)

;; Public functions
(define-public (log-action
  (action-type (string-ascii 50))
  (entity-type (string-ascii 50))
  (entity-id uint)
  (description (string-ascii 500))
  (metadata (string-ascii 1000)))
  (let
    (
      (log-id (var-get next-log-id))
      (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
      (current-batch (var-get next-batch-id))
    )
    ;; Allow logging from contract owner or system contracts
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len action-type) u0) ERR-INVALID-INPUT)
    (asserts! (> (len entity-type) u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)

    ;; Create audit log entry
    (map-set audit-logs
      { log-id: log-id }
      {
        timestamp: current-time,
        action-type: action-type,
        entity-type: entity-type,
        entity-id: entity-id,
        actor: tx-sender,
        description: description,
        metadata: metadata,
        batch-id: current-batch,
        verified: false
      }
    )

    ;; Update entity audit trail
    (let
      (
        (current-trail (default-to
          { first-log-id: log-id, last-log-id: log-id, total-logs: u0, last-updated: current-time }
          (get-entity-audit-summary entity-type entity-id)))
      )
      (map-set entity-audit-trail
        { entity-type: entity-type, entity-id: entity-id }
        {
          first-log-id: (get first-log-id current-trail),
          last-log-id: log-id,
          total-logs: (+ (get total-logs current-trail) u1),
          last-updated: current-time
        }
      )
    )

    (var-set next-log-id (+ log-id u1))
    (ok log-id)
  )
)

(define-public (create-audit-batch)
  (let
    (
      (batch-id (var-get next-batch-id))
      (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (map-set audit-batches
      { batch-id: batch-id }
      {
        batch-date: current-time,
        log-count: u0,
        batch-hash: "pending",
        verified-by: tx-sender,
        verification-date: u0
      }
    )

    (var-set next-batch-id (+ batch-id u1))
    (ok batch-id)
  )
)

(define-public (verify-audit-batch (batch-id uint) (batch-hash (string-ascii 64)))
  (let
    (
      (batch (unwrap! (get-audit-batch batch-id) ERR-LOG-NOT-FOUND))
      (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len batch-hash) u0) ERR-INVALID-INPUT)

    (map-set audit-batches
      { batch-id: batch-id }
      (merge batch {
        batch-hash: batch-hash,
        verification-date: current-time
      })
    )
    (ok true)
  )
)

(define-public (flag-suspicious-activity
  (professional-id uint)
  (alert-type (string-ascii 50))
  (description (string-ascii 500))
  (severity (string-ascii 20)))
  (let
    (
      (alert-id (var-get next-log-id))
      (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len alert-type) u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)

    (map-set fraud-alerts
      { alert-id: alert-id }
      {
        professional-id: professional-id,
        alert-type: alert-type,
        description: description,
        severity: severity,
        created-date: current-time,
        investigated: false,
        resolution: ""
      }
    )

    ;; Also log this as an audit event
    (try! (log-action
      "FRAUD_ALERT"
      "PROFESSIONAL"
      professional-id
      description
      (concat "Alert Type: " alert-type)))

    (ok alert-id)
  )
)

(define-public (investigate-fraud-alert (alert-id uint) (resolution (string-ascii 500)))
  (let
    (
      (alert (unwrap! (map-get? fraud-alerts { alert-id: alert-id }) ERR-LOG-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (get investigated alert)) ERR-INVALID-INPUT)
    (asserts! (> (len resolution) u0) ERR-INVALID-INPUT)

    (map-set fraud-alerts
      { alert-id: alert-id }
      (merge alert {
        investigated: true,
        resolution: resolution
      })
    )

    ;; Log the investigation
    (try! (log-action
      "FRAUD_INVESTIGATION"
      "PROFESSIONAL"
      (get professional-id alert)
      "Fraud alert investigated"
      resolution))

    (ok true)
  )
)

(define-public (bulk-verify-logs (start-log-id uint) (end-log-id uint))
  (let
    (
      (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= start-log-id end-log-id) ERR-INVALID-INPUT)

    ;; This is a simplified bulk verification
    ;; In practice, this would iterate through the range and verify each log
    (ok {
      verified-range: { start: start-log-id, end: end-log-id },
      verification-time: current-time,
      verified-by: tx-sender
    })
  )
)

;; Utility functions
(define-read-only (get-audit-statistics)
  (ok {
    total-logs: (var-get next-log-id),
    total-batches: (var-get next-batch-id),
    system-status: "OPERATIONAL"
  })
)

(define-read-only (search-logs-by-entity (entity-type (string-ascii 50)) (entity-id uint))
  (let
    (
      (trail (map-get? entity-audit-trail { entity-type: entity-type, entity-id: entity-id }))
    )
    (match trail
      trail-data (ok {
        entity-type: entity-type,
        entity-id: entity-id,
        first-log: (get first-log-id trail-data),
        last-log: (get last-log-id trail-data),
        total-logs: (get total-logs trail-data),
        last-updated: (get last-updated trail-data)
      })
      (ok {
        entity-type: entity-type,
        entity-id: entity-id,
        first-log: u0,
        last-log: u0,
        total-logs: u0,
        last-updated: u0
      })
    )
  )
)

(define-read-only (get-recent-activity (limit uint))
  (ok "Use off-chain indexing to get recent activity with pagination")
)
