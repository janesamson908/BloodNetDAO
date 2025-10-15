;; BloodNet Donor Registry Contract
;; Manages blood donor registration, donation history, and verification

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-DONOR-NOT-FOUND (err u101))
(define-constant ERR-DONOR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-BLOOD-TYPE (err u103))
(define-constant ERR-NOT-ELIGIBLE (err u104))
(define-constant ERR-INVALID-AGE (err u105))
(define-constant ERR-INVALID-WEIGHT (err u106))
(define-constant ERR-TOO-SOON-TO-DONATE (err u107))
(define-constant ERR-INVALID-HEALTH-STATUS (err u108))
(define-constant ERR-DONATION-NOT-FOUND (err u109))

;; Data Variables
(define-data-var next-donation-id uint u1)
(define-data-var contract-owner principal tx-sender)
(define-data-var min-donation-interval uint u8064) ;; ~8 weeks in blocks (~6min blocks)
(define-data-var min-donor-age uint u18)
(define-data-var min-donor-weight uint u110) ;; pounds

;; Blood type constants
(define-constant BLOOD-TYPE-O-NEG u1)
(define-constant BLOOD-TYPE-O-POS u2)
(define-constant BLOOD-TYPE-A-NEG u3)
(define-constant BLOOD-TYPE-A-POS u4)
(define-constant BLOOD-TYPE-B-NEG u5)
(define-constant BLOOD-TYPE-B-POS u6)
(define-constant BLOOD-TYPE-AB-NEG u7)
(define-constant BLOOD-TYPE-AB-POS u8)

;; Health status constants
(define-constant HEALTH-ELIGIBLE u1)
(define-constant HEALTH-TEMPORARILY-INELIGIBLE u2)
(define-constant HEALTH-PERMANENTLY-INELIGIBLE u3)
(define-constant HEALTH-PENDING-REVIEW u4)

;; Data Maps

;; Main donor registry
(define-map donors
    { donor-id: principal }
    {
        name: (string-ascii 50),
        blood-type: uint,
        age: uint,
        weight: uint,
        health-status: uint,
        total-donations: uint,
        last-donation-date: uint,
        registration-date: uint,
        verified: bool,
        reward-points: uint
    }
)

;; Donation history
(define-map donations
    { donation-id: uint }
    {
        donor-id: principal,
        donation-date: uint,
        blood-type: uint,
        volume-ml: uint,
        location: (string-ascii 100),
        test-results: (string-ascii 200),
        expiry-date: uint,
        status: uint, ;; available, used, expired, contaminated
        batch-number: (string-ascii 20)
    }
)

;; Health screening records
(define-map health-screenings
    { donor-id: principal, screening-date: uint }
    {
        hemoglobin-level: uint, ;; g/dL * 10 (e.g., 125 = 12.5 g/dL)
        blood-pressure-systolic: uint,
        blood-pressure-diastolic: uint,
        temperature: uint, ;; Fahrenheit * 10 (e.g., 986 = 98.6 deg F)
        pulse-rate: uint,
        screening-notes: (string-ascii 200),
        approved: bool,
        screener-id: principal
    }
)

;; Blood type verification records
(define-map blood-type-verifications
    { donor-id: principal }
    {
        verified-blood-type: uint,
        verification-date: uint,
        lab-technician: principal,
        double-checked: bool,
        verification-notes: (string-ascii 100)
    }
)

;; Donation statistics by blood type
(define-map blood-type-stats
    { blood-type: uint }
    {
        total-units: uint,
        available-units: uint,
        total-donors: uint
    }
)

;; Public Functions

;; Register a new blood donor
(define-public (register-donor
    (name (string-ascii 50))
    (blood-type uint)
    (age uint)
    (weight uint)
)
    (let 
        (
            (caller tx-sender)
        )
        ;; Check if donor already exists
        (asserts! (is-none (map-get? donors { donor-id: caller })) ERR-DONOR-ALREADY-EXISTS)
        
        ;; Validate inputs
        (asserts! (>= age (var-get min-donor-age)) ERR-INVALID-AGE)
        (asserts! (>= weight (var-get min-donor-weight)) ERR-INVALID-WEIGHT)
        (asserts! (and (>= blood-type BLOOD-TYPE-O-NEG) (<= blood-type BLOOD-TYPE-AB-POS)) ERR-INVALID-BLOOD-TYPE)
        
        ;; Create donor record
        (map-set donors
            { donor-id: caller }
            {
                name: name,
                blood-type: blood-type,
                age: age,
                weight: weight,
                health-status: HEALTH-PENDING-REVIEW,
                total-donations: u0,
                last-donation-date: u0,
                registration-date: stacks-block-height,
                verified: false,
                reward-points: u0
            }
        )
        
        (ok true)
    )
)

;; Update donor health status after screening
(define-public (update-health-status
    (donor-id principal)
    (hemoglobin-level uint)
    (blood-pressure-systolic uint)
    (blood-pressure-diastolic uint)
    (temperature uint)
    (pulse-rate uint)
    (screening-notes (string-ascii 200))
    (approved bool)
)
    (let 
        (
            (donor (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
            (caller tx-sender)
            (current-time stacks-block-height)
        )
        ;; Store screening record
        (map-set health-screenings
            { donor-id: donor-id, screening-date: current-time }
            {
                hemoglobin-level: hemoglobin-level,
                blood-pressure-systolic: blood-pressure-systolic,
                blood-pressure-diastolic: blood-pressure-diastolic,
                temperature: temperature,
                pulse-rate: pulse-rate,
                screening-notes: screening-notes,
                approved: approved,
                screener-id: caller
            }
        )
        
        ;; Update donor health status
        (let 
            (
                (new-status (if approved HEALTH-ELIGIBLE HEALTH-TEMPORARILY-INELIGIBLE))
            )
            (map-set donors
                { donor-id: donor-id }
                (merge donor { health-status: new-status })
            )
        )
        
        (ok true)
    )
)

;; Verify blood type with lab confirmation
(define-public (verify-blood-type
    (donor-id principal)
    (verified-blood-type uint)
    (verification-notes (string-ascii 100))
)
    (let 
        (
            (donor (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
            (caller tx-sender)
        )
        ;; Validate blood type
        (asserts! (and (>= verified-blood-type BLOOD-TYPE-O-NEG) (<= verified-blood-type BLOOD-TYPE-AB-POS)) ERR-INVALID-BLOOD-TYPE)
        
        ;; Store verification record
        (map-set blood-type-verifications
            { donor-id: donor-id }
            {
                verified-blood-type: verified-blood-type,
                verification-date: stacks-block-height,
                lab-technician: caller,
                double-checked: false,
                verification-notes: verification-notes
            }
        )
        
        ;; Update donor record with verified blood type and status
        (map-set donors
            { donor-id: donor-id }
            (merge donor { 
                blood-type: verified-blood-type,
                verified: true 
            })
        )
        
        (ok true)
    )
)

;; Record a new blood donation
(define-public (record-donation
    (donor-id principal)
    (volume-ml uint)
    (location (string-ascii 100))
    (test-results (string-ascii 200))
    (batch-number (string-ascii 20))
)
    (let 
        (
            (donation-id (var-get next-donation-id))
            (donor (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
            (current-time stacks-block-height)
            (last-donation (get last-donation-date donor))
            (blood-type (get blood-type donor))
        )
        ;; Check donor eligibility
        (asserts! (is-eq (get health-status donor) HEALTH-ELIGIBLE) ERR-NOT-ELIGIBLE)
        (asserts! (get verified donor) ERR-NOT-ELIGIBLE)
        
        ;; Check minimum interval between donations
        (asserts! 
            (or 
                (is-eq last-donation u0)
                (>= (- current-time last-donation) (var-get min-donation-interval))
            )
            ERR-TOO-SOON-TO-DONATE
        )
        
        ;; Calculate expiry date (35 days for whole blood)
        (let 
            (
                (expiry-date (+ current-time u5040)) ;; ~35 days in blocks
            )
            
            ;; Record donation
            (map-set donations
                { donation-id: donation-id }
                {
                    donor-id: donor-id,
                    donation-date: current-time,
                    blood-type: blood-type,
                    volume-ml: volume-ml,
                    location: location,
                    test-results: test-results,
                    expiry-date: expiry-date,
                    status: u1, ;; available
                    batch-number: batch-number
                }
            )
            
            ;; Update donor statistics
            (map-set donors
                { donor-id: donor-id }
                (merge donor {
                    total-donations: (+ (get total-donations donor) u1),
                    last-donation-date: current-time,
                    reward-points: (+ (get reward-points donor) u100) ;; 100 points per donation
                })
            )
            
            ;; Update blood type statistics
            (let 
                (
                    (current-stats (default-to 
                        { total-units: u0, available-units: u0, total-donors: u0 }
                        (map-get? blood-type-stats { blood-type: blood-type })))
                )
                (map-set blood-type-stats
                    { blood-type: blood-type }
                    {
                        total-units: (+ (get total-units current-stats) u1),
                        available-units: (+ (get available-units current-stats) u1),
                        total-donors: (get total-donors current-stats)
                    }
                )
            )
            
            ;; Increment donation ID counter
            (var-set next-donation-id (+ donation-id u1))
            
            (ok donation-id)
        )
    )
)

;; Update donation status (used, expired, contaminated)
(define-public (update-donation-status
    (donation-id uint)
    (new-status uint)
)
    (let 
        (
            (donation (unwrap! (map-get? donations { donation-id: donation-id }) ERR-DONATION-NOT-FOUND))
            (blood-type (get blood-type donation))
        )
        ;; Update donation status
        (map-set donations
            { donation-id: donation-id }
            (merge donation { status: new-status })
        )
        
        ;; Update blood type statistics if status changed from available to used/expired
        (if (and (is-eq (get status donation) u1) (not (is-eq new-status u1)))
            (let 
                (
                    (current-stats (default-to 
                        { total-units: u0, available-units: u0, total-donors: u0 }
                        (map-get? blood-type-stats { blood-type: blood-type })))
                )
                (map-set blood-type-stats
                    { blood-type: blood-type }
                    (merge current-stats {
                        available-units: (if (> (get available-units current-stats) u0)
                            (- (get available-units current-stats) u1)
                            u0)
                    })
                )
            )
            true
        )
        
        (ok true)
    )
)

;; Check donor eligibility for donation
(define-public (check-eligibility (donor-id principal))
    (let 
        (
            (donor (unwrap! (map-get? donors { donor-id: donor-id }) ERR-DONOR-NOT-FOUND))
            (current-time stacks-block-height)
            (last-donation (get last-donation-date donor))
        )
        (ok {
            eligible: (and 
                (is-eq (get health-status donor) HEALTH-ELIGIBLE)
                (get verified donor)
                (or 
                    (is-eq last-donation u0)
                    (>= (- current-time last-donation) (var-get min-donation-interval))
                )
            ),
            health-status: (get health-status donor),
            verified: (get verified donor),
            days-until-eligible: (if (is-eq last-donation u0)
                u0
                (let 
                    (
                        (blocks-since-last (- current-time last-donation))
                        (blocks-needed (var-get min-donation-interval))
                    )
                    (if (>= blocks-since-last blocks-needed)
                        u0
                        (/ (- blocks-needed blocks-since-last) u144) ;; blocks to days
                    )
                )
            )
        })
    )
)

;; Read-only Functions

;; Get donor information
(define-read-only (get-donor-info (donor-id principal))
    (map-get? donors { donor-id: donor-id })
)

;; Get donation information
(define-read-only (get-donation-info (donation-id uint))
    (map-get? donations { donation-id: donation-id })
)

;; Get health screening record
(define-read-only (get-health-screening (donor-id principal) (screening-date uint))
    (map-get? health-screenings { donor-id: donor-id, screening-date: screening-date })
)

;; Get blood type verification
(define-read-only (get-blood-type-verification (donor-id principal))
    (map-get? blood-type-verifications { donor-id: donor-id })
)

;; Get blood type statistics
(define-read-only (get-blood-type-stats (blood-type uint))
    (map-get? blood-type-stats { blood-type: blood-type })
)

;; Get next donation ID
(define-read-only (get-next-donation-id)
    (var-get next-donation-id)
)

;; Get minimum donation interval
(define-read-only (get-min-donation-interval)
    (var-get min-donation-interval)
)

;; Convert blood type code to string (for display purposes)
(define-read-only (blood-type-to-string (blood-type uint))
    (if (is-eq blood-type BLOOD-TYPE-O-NEG) "O-"
        (if (is-eq blood-type BLOOD-TYPE-O-POS) "O+"
            (if (is-eq blood-type BLOOD-TYPE-A-NEG) "A-"
                (if (is-eq blood-type BLOOD-TYPE-A-POS) "A+"
                    (if (is-eq blood-type BLOOD-TYPE-B-NEG) "B-"
                        (if (is-eq blood-type BLOOD-TYPE-B-POS) "B+"
                            (if (is-eq blood-type BLOOD-TYPE-AB-NEG) "AB-"
                                (if (is-eq blood-type BLOOD-TYPE-AB-POS) "AB+"
                                    "Unknown"
                                )
                            )
                        )
                    )
                )
            )
        )
    )
)

;; Get contract owner
(define-read-only (get-contract-owner)
    (var-get contract-owner)
)

;; title: donor-registry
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

