;; BloodNet Recipient Manager Contract
;; Handles blood recipient requests, matching, and distribution tracking

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-RECIPIENT-NOT-FOUND (err u201))
(define-constant ERR-REQUEST-NOT-FOUND (err u202))
(define-constant ERR-INVALID-BLOOD-TYPE (err u203))
(define-constant ERR-INVALID-PRIORITY (err u204))
(define-constant ERR-INSUFFICIENT-INVENTORY (err u205))
(define-constant ERR-REQUEST-ALREADY-FULFILLED (err u206))
(define-constant ERR-REQUEST-ALREADY-CANCELLED (err u207))
(define-constant ERR-INVALID-HOSPITAL-ID (err u208))
(define-constant ERR-INCOMPATIBLE-BLOOD-TYPE (err u209))
(define-constant ERR-INVALID-UNITS-REQUESTED (err u210))

;; Data Variables
(define-data-var next-request-id uint u1)
(define-data-var next-recipient-id uint u1)
(define-data-var contract-owner principal tx-sender)
(define-data-var emergency-threshold uint u5) ;; Emergency priority threshold

;; Blood type constants (matching donor-registry)
(define-constant BLOOD-TYPE-O-NEG u1)
(define-constant BLOOD-TYPE-O-POS u2)
(define-constant BLOOD-TYPE-A-NEG u3)
(define-constant BLOOD-TYPE-A-POS u4)
(define-constant BLOOD-TYPE-B-NEG u5)
(define-constant BLOOD-TYPE-B-POS u6)
(define-constant BLOOD-TYPE-AB-NEG u7)
(define-constant BLOOD-TYPE-AB-POS u8)

;; Priority constants
(define-constant PRIORITY-ROUTINE u1)
(define-constant PRIORITY-URGENT u2)
(define-constant PRIORITY-EMERGENCY u3)
(define-constant PRIORITY-CRITICAL u4)

;; Request status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-FULFILLED u3)
(define-constant STATUS-CANCELLED u4)
(define-constant STATUS-EXPIRED u5)

;; Data Maps

;; Recipient registry
(define-map recipients
    { recipient-id: uint }
    {
        patient-id: (string-ascii 50),
        blood-type: uint,
        hospital-id: (string-ascii 20),
        attending-physician: principal,
        registration-date: uint,
        medical-notes: (string-ascii 500),
        active-requests: uint
    }
)

;; Blood requests
(define-map blood-requests
    { request-id: uint }
    {
        recipient-id: uint,
        requesting-hospital: (string-ascii 20),
        blood-type-needed: uint,
        units-requested: uint,
        priority-level: uint,
        request-date: uint,
        needed-by-date: uint,
        status: uint,
        medical-justification: (string-ascii 300),
        approved-by: (optional principal),
        fulfilled-date: (optional uint)
    }
)

;; Blood allocation tracking
(define-map blood-allocations
    { request-id: uint, donation-id: uint }
    {
        allocated-date: uint,
        allocated-by: principal,
        units-allocated: uint,
        delivery-status: uint, ;; prepared, in-transit, delivered, transfused
        delivery-notes: (string-ascii 200)
    }
)

;; Hospital registry
(define-map hospitals
    { hospital-id: (string-ascii 20) }
    {
        name: (string-ascii 100),
        location: (string-ascii 100),
        authorized-personnel: (list 10 principal),
        total-requests: uint,
        emergency-contact: principal
    }
)

;; Blood compatibility matrix for matching
(define-map compatibility-matrix
    { recipient-type: uint, donor-type: uint }
    { compatible: bool }
)

;; Request queue by priority
(define-map priority-queue
    { priority-level: uint }
    { request-count: uint, oldest-request: uint }
)

;; Public Functions

;; Register a new blood recipient
(define-public (register-recipient
    (patient-id (string-ascii 50))
    (blood-type uint)
    (hospital-id (string-ascii 20))
    (medical-notes (string-ascii 500))
)
    (let 
        (
            (recipient-id (var-get next-recipient-id))
            (caller tx-sender)
        )
        ;; Validate inputs
        (asserts! (and (>= blood-type BLOOD-TYPE-O-NEG) (<= blood-type BLOOD-TYPE-AB-POS)) ERR-INVALID-BLOOD-TYPE)
        
        ;; Create recipient record
        (map-set recipients
            { recipient-id: recipient-id }
            {
                patient-id: patient-id,
                blood-type: blood-type,
                hospital-id: hospital-id,
                attending-physician: caller,
                registration-date: stacks-block-height,
                medical-notes: medical-notes,
                active-requests: u0
            }
        )
        
        ;; Increment recipient ID counter
        (var-set next-recipient-id (+ recipient-id u1))
        
        (ok recipient-id)
    )
)

;; Create a new blood request
(define-public (create-blood-request
    (recipient-id uint)
    (blood-type-needed uint)
    (units-requested uint)
    (priority-level uint)
    (needed-by-date uint)
    (medical-justification (string-ascii 300))
)
    (let 
        (
            (request-id (var-get next-request-id))
            (recipient (unwrap! (map-get? recipients { recipient-id: recipient-id }) ERR-RECIPIENT-NOT-FOUND))
            (caller tx-sender)
            (current-time stacks-block-height)
        )
        ;; Validate inputs
        (asserts! (and (>= blood-type-needed BLOOD-TYPE-O-NEG) (<= blood-type-needed BLOOD-TYPE-AB-POS)) ERR-INVALID-BLOOD-TYPE)
        (asserts! (> units-requested u0) ERR-INVALID-UNITS-REQUESTED)
        (asserts! (and (>= priority-level PRIORITY-ROUTINE) (<= priority-level PRIORITY-CRITICAL)) ERR-INVALID-PRIORITY)
        (asserts! (> needed-by-date current-time) ERR-INVALID-PRIORITY)
        
        ;; Check blood type compatibility
        (asserts! 
            (is-blood-compatible (get blood-type recipient) blood-type-needed)
            ERR-INCOMPATIBLE-BLOOD-TYPE
        )
        
        ;; Create blood request
        (map-set blood-requests
            { request-id: request-id }
            {
                recipient-id: recipient-id,
                requesting-hospital: (get hospital-id recipient),
                blood-type-needed: blood-type-needed,
                units-requested: units-requested,
                priority-level: priority-level,
                request-date: current-time,
                needed-by-date: needed-by-date,
                status: STATUS-PENDING,
                medical-justification: medical-justification,
                approved-by: none,
                fulfilled-date: none
            }
        )
        
        ;; Update recipient active requests count
        (map-set recipients
            { recipient-id: recipient-id }
            (merge recipient { active-requests: (+ (get active-requests recipient) u1) })
        )
        
        ;; Update priority queue statistics
        (update-priority-queue priority-level request-id)
        
        ;; Increment request ID counter
        (var-set next-request-id (+ request-id u1))
        
        (ok request-id)
    )
)

;; Approve a blood request
(define-public (approve-blood-request (request-id uint))
    (let 
        (
            (request (unwrap! (map-get? blood-requests { request-id: request-id }) ERR-REQUEST-NOT-FOUND))
            (caller tx-sender)
        )
        ;; Check if request is still pending
        (asserts! (is-eq (get status request) STATUS-PENDING) ERR-REQUEST-ALREADY-FULFILLED)
        
        ;; Update request status
        (map-set blood-requests
            { request-id: request-id }
            (merge request { 
                status: STATUS-APPROVED,
                approved-by: (some caller)
            })
        )
        
        (ok true)
    )
)

;; Allocate blood units to a request
(define-public (allocate-blood
    (request-id uint)
    (donation-id uint)
    (units-allocated uint)
)
    (let 
        (
            (request (unwrap! (map-get? blood-requests { request-id: request-id }) ERR-REQUEST-NOT-FOUND))
            (caller tx-sender)
        )
        ;; Check if request is approved
        (asserts! (is-eq (get status request) STATUS-APPROVED) ERR-REQUEST-NOT-FOUND)
        
        ;; Create allocation record
        (map-set blood-allocations
            { request-id: request-id, donation-id: donation-id }
            {
                allocated-date: stacks-block-height,
                allocated-by: caller,
                units-allocated: units-allocated,
                delivery-status: u1, ;; prepared
                delivery-notes: ""
            }
        )
        
        (ok true)
    )
)

;; Update request status to fulfilled
(define-public (fulfill-blood-request (request-id uint))
    (let 
        (
            (request (unwrap! (map-get? blood-requests { request-id: request-id }) ERR-REQUEST-NOT-FOUND))
            (recipient-id (get recipient-id request))
            (recipient (unwrap! (map-get? recipients { recipient-id: recipient-id }) ERR-RECIPIENT-NOT-FOUND))
        )
        ;; Check if request is approved
        (asserts! (is-eq (get status request) STATUS-APPROVED) ERR-REQUEST-ALREADY-FULFILLED)
        
        ;; Update request status
        (map-set blood-requests
            { request-id: request-id }
            (merge request { 
                status: STATUS-FULFILLED,
                fulfilled-date: (some stacks-block-height)
            })
        )
        
        ;; Update recipient active requests count
        (map-set recipients
            { recipient-id: recipient-id }
            (merge recipient { 
                active-requests: (if (> (get active-requests recipient) u0)
                    (- (get active-requests recipient) u1)
                    u0)
            })
        )
        
        (ok true)
    )
)

;; Cancel a blood request
(define-public (cancel-blood-request (request-id uint) (reason (string-ascii 200)))
    (let 
        (
            (request (unwrap! (map-get? blood-requests { request-id: request-id }) ERR-REQUEST-NOT-FOUND))
            (recipient-id (get recipient-id request))
            (recipient (unwrap! (map-get? recipients { recipient-id: recipient-id }) ERR-RECIPIENT-NOT-FOUND))
        )
        ;; Check if request can be cancelled
        (asserts! 
            (or 
                (is-eq (get status request) STATUS-PENDING)
                (is-eq (get status request) STATUS-APPROVED)
            )
            ERR-REQUEST-ALREADY-CANCELLED
        )
        
        ;; Update request status
        (map-set blood-requests
            { request-id: request-id }
            (merge request { status: STATUS-CANCELLED })
        )
        
        ;; Update recipient active requests count
        (map-set recipients
            { recipient-id: recipient-id }
            (merge recipient { 
                active-requests: (if (> (get active-requests recipient) u0)
                    (- (get active-requests recipient) u1)
                    u0)
            })
        )
        
        (ok true)
    )
)

;; Register a hospital
(define-public (register-hospital
    (hospital-id (string-ascii 20))
    (name (string-ascii 100))
    (location (string-ascii 100))
    (emergency-contact principal)
)
    (let 
        (
            (caller tx-sender)
        )
        ;; Create hospital record
        (map-set hospitals
            { hospital-id: hospital-id }
            {
                name: name,
                location: location,
                authorized-personnel: (list caller),
                total-requests: u0,
                emergency-contact: emergency-contact
            }
        )
        
        (ok true)
    )
)

;; Private helper functions

;; Check blood type compatibility
(define-private (is-blood-compatible (recipient-type uint) (donor-type uint))
    (or
        ;; Universal donor O- can give to anyone
        (is-eq donor-type BLOOD-TYPE-O-NEG)
        ;; Same blood type always compatible
        (is-eq recipient-type donor-type)
        ;; O+ can receive from O- and O+
        (and (is-eq recipient-type BLOOD-TYPE-O-POS) 
             (or (is-eq donor-type BLOOD-TYPE-O-NEG) (is-eq donor-type BLOOD-TYPE-O-POS)))
        ;; A- can receive from O- and A-
        (and (is-eq recipient-type BLOOD-TYPE-A-NEG)
             (or (is-eq donor-type BLOOD-TYPE-O-NEG) (is-eq donor-type BLOOD-TYPE-A-NEG)))
        ;; A+ can receive from O-, O+, A-, A+
        (and (is-eq recipient-type BLOOD-TYPE-A-POS)
             (or (is-eq donor-type BLOOD-TYPE-O-NEG) (is-eq donor-type BLOOD-TYPE-O-POS)
                 (is-eq donor-type BLOOD-TYPE-A-NEG) (is-eq donor-type BLOOD-TYPE-A-POS)))
        ;; B- can receive from O- and B-
        (and (is-eq recipient-type BLOOD-TYPE-B-NEG)
             (or (is-eq donor-type BLOOD-TYPE-O-NEG) (is-eq donor-type BLOOD-TYPE-B-NEG)))
        ;; B+ can receive from O-, O+, B-, B+
        (and (is-eq recipient-type BLOOD-TYPE-B-POS)
             (or (is-eq donor-type BLOOD-TYPE-O-NEG) (is-eq donor-type BLOOD-TYPE-O-POS)
                 (is-eq donor-type BLOOD-TYPE-B-NEG) (is-eq donor-type BLOOD-TYPE-B-POS)))
        ;; AB- can receive from O-, A-, B-, AB-
        (and (is-eq recipient-type BLOOD-TYPE-AB-NEG)
             (or (is-eq donor-type BLOOD-TYPE-O-NEG) (is-eq donor-type BLOOD-TYPE-A-NEG)
                 (is-eq donor-type BLOOD-TYPE-B-NEG) (is-eq donor-type BLOOD-TYPE-AB-NEG)))
        ;; AB+ is universal recipient (can receive from all types)
        (is-eq recipient-type BLOOD-TYPE-AB-POS)
    )
)

;; Update priority queue statistics
(define-private (update-priority-queue (priority-level uint) (request-id uint))
    (let 
        (
            (current-queue (default-to 
                { request-count: u0, oldest-request: u0 }
                (map-get? priority-queue { priority-level: priority-level })))
        )
        (map-set priority-queue
            { priority-level: priority-level }
            {
                request-count: (+ (get request-count current-queue) u1),
                oldest-request: (if (is-eq (get request-count current-queue) u0)
                    request-id
                    (get oldest-request current-queue))
            }
        )
    )
)

;; Read-only Functions

;; Get recipient information
(define-read-only (get-recipient-info (recipient-id uint))
    (map-get? recipients { recipient-id: recipient-id })
)

;; Get blood request information
(define-read-only (get-blood-request-info (request-id uint))
    (map-get? blood-requests { request-id: request-id })
)

;; Get blood allocation information
(define-read-only (get-blood-allocation (request-id uint) (donation-id uint))
    (map-get? blood-allocations { request-id: request-id, donation-id: donation-id })
)

;; Get hospital information
(define-read-only (get-hospital-info (hospital-id (string-ascii 20)))
    (map-get? hospitals { hospital-id: hospital-id })
)

;; Get priority queue statistics
(define-read-only (get-priority-queue-stats (priority-level uint))
    (map-get? priority-queue { priority-level: priority-level })
)

;; Check blood compatibility
(define-read-only (check-blood-compatibility (recipient-type uint) (donor-type uint))
    (is-blood-compatible recipient-type donor-type)
)

;; Get next request ID
(define-read-only (get-next-request-id)
    (var-get next-request-id)
)

;; Get next recipient ID
(define-read-only (get-next-recipient-id)
    (var-get next-recipient-id)
)

;; Get emergency threshold
(define-read-only (get-emergency-threshold)
    (var-get emergency-threshold)
)

;; Get contract owner
(define-read-only (get-contract-owner)
    (var-get contract-owner)
)

;; title: recipient-manager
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

