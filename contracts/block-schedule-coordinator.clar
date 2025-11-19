;; Block Schedule Coordinator Contract
;; Create time blocks, allocate procedure slots, optimize provider schedules, manage cancellations, and maximize practice efficiency

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-block-unavailable (err u105))
(define-constant err-invalid-duration (err u106))
(define-constant err-provider-not-found (err u107))

;; Block duration constants (in minutes)
(define-constant duration-hygiene-min u45)
(define-constant duration-hygiene-max u60)
(define-constant duration-basic u90)
(define-constant duration-complex u240)

;; Data Variables
(define-data-var block-nonce uint u0)
(define-data-var provider-nonce uint u0)
(define-data-var appointment-nonce uint u0)
(define-data-var cancellation-nonce uint u0)

;; Data Maps

;; Time Blocks
(define-map time-blocks
  { block-id: uint }
  {
    start-time: uint,
    duration: uint,
    procedure-type: (string-ascii 50),
    provider-id: uint,
    room-number: uint,
    status: (string-ascii 20),
    created-by: principal,
    created-at: uint
  }
)

;; Provider Information
(define-map providers
  { provider-id: uint }
  {
    name: (string-ascii 100),
    specialization: (string-ascii 50),
    active: bool,
    registered-by: principal,
    registered-at: uint
  }
)

;; Appointments
(define-map appointments
  { appointment-id: uint }
  {
    block-id: uint,
    patient-name: (string-ascii 100),
    patient-id: (string-ascii 50),
    procedure-notes: (string-ascii 200),
    status: (string-ascii 20),
    booked-by: principal,
    booked-at: uint
  }
)

;; Cancellations
(define-map cancellations
  { cancellation-id: uint }
  {
    appointment-id: uint,
    block-id: uint,
    reason: (string-ascii 200),
    cancelled-by: principal,
    cancelled-at: uint,
    rescheduled: bool
  }
)

;; Provider Statistics
(define-map provider-stats
  { provider-id: uint }
  {
    total-blocks: uint,
    booked-blocks: uint,
    completed-blocks: uint,
    cancelled-blocks: uint
  }
)

;; Block to Appointment Index
(define-map block-appointments
  { block-id: uint }
  { appointment-id: uint }
)

;; Authorization Map
(define-map authorized-staff
  { staff: principal }
  { authorized: bool }
)

;; Private Functions

(define-private (is-authorized (caller principal))
  (or 
    (is-eq caller contract-owner)
    (default-to false (get authorized (map-get? authorized-staff { staff: caller })))
  )
)

(define-private (update-provider-stats (provider-id uint) (stat-type (string-ascii 20)))
  (let (
    (current-stats (default-to 
      { total-blocks: u0, booked-blocks: u0, completed-blocks: u0, cancelled-blocks: u0 }
      (map-get? provider-stats { provider-id: provider-id })
    ))
  )
    (if (is-eq stat-type "total")
      (map-set provider-stats { provider-id: provider-id }
        (merge current-stats { total-blocks: (+ (get total-blocks current-stats) u1) })
      )
      (if (is-eq stat-type "booked")
        (map-set provider-stats { provider-id: provider-id }
          (merge current-stats { booked-blocks: (+ (get booked-blocks current-stats) u1) })
        )
        (if (is-eq stat-type "completed")
          (map-set provider-stats { provider-id: provider-id }
            (merge current-stats { completed-blocks: (+ (get completed-blocks current-stats) u1) })
          )
          (if (is-eq stat-type "cancelled")
            (map-set provider-stats { provider-id: provider-id }
              (merge current-stats { cancelled-blocks: (+ (get cancelled-blocks current-stats) u1) })
            )
            false
          )
        )
      )
    )
  )
)

;; Public Functions

;; Register Provider
(define-public (register-provider (name (string-ascii 100)) (specialization (string-ascii 50)))
  (let (
    (provider-id (+ (var-get provider-nonce) u1))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    
    (map-set providers
      { provider-id: provider-id }
      {
        name: name,
        specialization: specialization,
        active: true,
        registered-by: tx-sender,
        registered-at: block-height
      }
    )
    
    (var-set provider-nonce provider-id)
    (ok provider-id)
  )
)

;; Create Time Block
(define-public (create-time-block (start-time uint) (duration uint) 
                                  (procedure-type (string-ascii 50)) 
                                  (provider-id uint) (room-number uint))
  (let (
    (block-id (+ (var-get block-nonce) u1))
    (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) err-provider-not-found))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (get active provider-data) err-provider-not-found)
    (asserts! (>= duration duration-hygiene-min) err-invalid-duration)
    
    (map-set time-blocks
      { block-id: block-id }
      {
        start-time: start-time,
        duration: duration,
        procedure-type: procedure-type,
        provider-id: provider-id,
        room-number: room-number,
        status: "available",
        created-by: tx-sender,
        created-at: block-height
      }
    )
    
    (update-provider-stats provider-id "total")
    (var-set block-nonce block-id)
    (ok block-id)
  )
)

;; Book Appointment
(define-public (book-appointment (block-id uint) (patient-name (string-ascii 100)) 
                                 (patient-id (string-ascii 50)) 
                                 (procedure-notes (string-ascii 200)))
  (let (
    (appointment-id (+ (var-get appointment-nonce) u1))
    (block-data (unwrap! (map-get? time-blocks { block-id: block-id }) err-not-found))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (is-eq (get status block-data) "available") err-block-unavailable)
    
    ;; Create appointment
    (map-set appointments
      { appointment-id: appointment-id }
      {
        block-id: block-id,
        patient-name: patient-name,
        patient-id: patient-id,
        procedure-notes: procedure-notes,
        status: "scheduled",
        booked-by: tx-sender,
        booked-at: block-height
      }
    )
    
    ;; Update block status
    (map-set time-blocks
      { block-id: block-id }
      (merge block-data { status: "booked" })
    )
    
    ;; Link block to appointment
    (map-set block-appointments
      { block-id: block-id }
      { appointment-id: appointment-id }
    )
    
    (update-provider-stats (get provider-id block-data) "booked")
    (var-set appointment-nonce appointment-id)
    (ok appointment-id)
  )
)

;; Cancel Appointment
(define-public (cancel-appointment (appointment-id uint) (reason (string-ascii 200)))
  (let (
    (cancellation-id (+ (var-get cancellation-nonce) u1))
    (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
    (block-id (get block-id appointment-data))
    (block-data (unwrap! (map-get? time-blocks { block-id: block-id }) err-not-found))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (or (is-eq (get status appointment-data) "scheduled") 
                  (is-eq (get status appointment-data) "confirmed")) err-invalid-status)
    
    ;; Create cancellation record
    (map-set cancellations
      { cancellation-id: cancellation-id }
      {
        appointment-id: appointment-id,
        block-id: block-id,
        reason: reason,
        cancelled-by: tx-sender,
        cancelled-at: block-height,
        rescheduled: false
      }
    )
    
    ;; Update appointment status
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data { status: "cancelled" })
    )
    
    ;; Release block
    (map-set time-blocks
      { block-id: block-id }
      (merge block-data { status: "available" })
    )
    
    (update-provider-stats (get provider-id block-data) "cancelled")
    (var-set cancellation-nonce cancellation-id)
    (ok cancellation-id)
  )
)

;; Complete Appointment
(define-public (complete-appointment (appointment-id uint))
  (let (
    (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
    (block-id (get block-id appointment-data))
    (block-data (unwrap! (map-get? time-blocks { block-id: block-id }) err-not-found))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (or (is-eq (get status appointment-data) "scheduled") 
                  (is-eq (get status appointment-data) "confirmed")) err-invalid-status)
    
    ;; Update appointment status
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data { status: "completed" })
    )
    
    ;; Update block status
    (map-set time-blocks
      { block-id: block-id }
      (merge block-data { status: "completed" })
    )
    
    (update-provider-stats (get provider-id block-data) "completed")
    (ok true)
  )
)

;; Reschedule Appointment
(define-public (reschedule-appointment (appointment-id uint) (new-block-id uint))
  (let (
    (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
    (old-block-id (get block-id appointment-data))
    (old-block-data (unwrap! (map-get? time-blocks { block-id: old-block-id }) err-not-found))
    (new-block-data (unwrap! (map-get? time-blocks { block-id: new-block-id }) err-not-found))
  )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (is-eq (get status new-block-data) "available") err-block-unavailable)
    
    ;; Release old block
    (map-set time-blocks
      { block-id: old-block-id }
      (merge old-block-data { status: "available" })
    )
    
    ;; Book new block
    (map-set time-blocks
      { block-id: new-block-id }
      (merge new-block-data { status: "booked" })
    )
    
    ;; Update appointment
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data { block-id: new-block-id })
    )
    
    ;; Update block-appointment link
    (map-set block-appointments
      { block-id: new-block-id }
      { appointment-id: appointment-id }
    )
    
    (ok true)
  )
)

;; Authorize Staff
(define-public (authorize-staff (staff principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-staff { staff: staff } { authorized: true })
    (ok true)
  )
)

;; Revoke Staff Authorization
(define-public (revoke-staff (staff principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-staff { staff: staff } { authorized: false })
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-time-block (block-id uint))
  (map-get? time-blocks { block-id: block-id })
)

(define-read-only (get-provider (provider-id uint))
  (map-get? providers { provider-id: provider-id })
)

(define-read-only (get-appointment (appointment-id uint))
  (map-get? appointments { appointment-id: appointment-id })
)

(define-read-only (get-cancellation (cancellation-id uint))
  (map-get? cancellations { cancellation-id: cancellation-id })
)

(define-read-only (get-provider-stats (provider-id uint))
  (map-get? provider-stats { provider-id: provider-id })
)

(define-read-only (get-block-appointment (block-id uint))
  (map-get? block-appointments { block-id: block-id })
)

(define-read-only (is-staff-authorized (staff principal))
  (is-authorized staff)
)

(define-read-only (get-current-block-nonce)
  (var-get block-nonce)
)

(define-read-only (get-current-provider-nonce)
  (var-get provider-nonce)
)

(define-read-only (get-current-appointment-nonce)
  (var-get appointment-nonce)
)

(define-read-only (get-current-cancellation-nonce)
  (var-get cancellation-nonce)
)


;; title: block-schedule-coordinator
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

