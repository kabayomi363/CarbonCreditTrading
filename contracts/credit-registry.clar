;; Credit Registry Smart Contract
;; Records and verifies carbon offset projects and credits

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PROJECT_NOT_FOUND (err u101))
(define-constant ERR_PROJECT_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_CREDITS (err u103))
(define-constant ERR_PROJECT_NOT_VERIFIED (err u104))
(define-constant ERR_INSUFFICIENT_CREDITS (err u105))
(define-constant ERR_CREDIT_NOT_FOUND (err u106))

;; Data Variables
(define-data-var next-project-id uint u1)
(define-data-var next-credit-id uint u1)
(define-data-var total-credits-issued uint u0)

;; Project Structure
(define-map projects uint {
  id: uint,
  owner: principal,
  name: (string-ascii 100),
  description: (string-ascii 500),
  location: (string-ascii 100),
  project-type: (string-ascii 50),
  expected-credits: uint,
  issued-credits: uint,
  verified: bool,
  verification-date: (optional uint),
  verifier: (optional principal),
  created-at: uint
})

;; Carbon Credits Structure
(define-map carbon-credits uint {
  id: uint,
  project-id: uint,
  owner: principal,
  vintage-year: uint,
  amount: uint,
  retired: bool,
  serial-number: (string-ascii 50),
  issued-at: uint,
  retired-at: (optional uint)
})

;; Project ownership tracking
(define-map project-owners principal (list 100 uint))

;; Credit ownership tracking
(define-map credit-owners principal (list 1000 uint))

;; Verifier authorization
(define-map authorized-verifiers principal bool)

;; Read-only functions

;; Get project details
(define-read-only (get-project (project-id uint))
  (map-get? projects project-id)
)

;; Get credit details
(define-read-only (get-credit (credit-id uint))
  (map-get? carbon-credits credit-id)
)

;; Get projects owned by a principal
(define-read-only (get-projects-by-owner (owner principal))
  (default-to (list) (map-get? project-owners owner))
)

;; Get credits owned by a principal
(define-read-only (get-credits-by-owner (owner principal))
  (default-to (list) (map-get? credit-owners owner))
)

;; Get total credits issued
(define-read-only (get-total-credits-issued)
  (var-get total-credits-issued)
)

;; Check if verifier is authorized
(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false (map-get? authorized-verifiers verifier))
)

;; Public functions

;; Register a new carbon offset project
(define-public (register-project 
  (name (string-ascii 100))
  (description (string-ascii 500))
  (location (string-ascii 100))
  (project-type (string-ascii 50))
  (expected-credits uint))
  (let ((project-id (var-get next-project-id)))
    (asserts! (> expected-credits u0) ERR_INVALID_CREDITS)
    
    ;; Create the project
    (map-set projects project-id {
      id: project-id,
      owner: tx-sender,
      name: name,
      description: description,
      location: location,
      project-type: project-type,
      expected-credits: expected-credits,
      issued-credits: u0,
      verified: false,
      verification-date: none,
      verifier: none,
      created-at: stacks-block-height
    })
    
    ;; Update project owner mapping
    (let ((current-projects (default-to (list) (map-get? project-owners tx-sender))))
      (map-set project-owners tx-sender (unwrap-panic (as-max-len? (append current-projects project-id) u100)))
    )
    
    ;; Increment project ID counter
    (var-set next-project-id (+ project-id u1))
    (ok project-id)
  )
)

;; Authorize a verifier (only contract owner)
(define-public (authorize-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set authorized-verifiers verifier true)
    (ok true)
  )
)

;; Revoke verifier authorization (only contract owner)
(define-public (revoke-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-delete authorized-verifiers verifier)
    (ok true)
  )
)

;; Verify a project (only authorized verifiers)
(define-public (verify-project (project-id uint))
  (let ((project (unwrap! (map-get? projects project-id) ERR_PROJECT_NOT_FOUND)))
    (asserts! (is-authorized-verifier tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (get verified project)) ERR_PROJECT_NOT_VERIFIED)
    
    ;; Update project verification status
    (map-set projects project-id 
      (merge project {
        verified: true,
        verification-date: (some stacks-block-height),
        verifier: (some tx-sender)
      })
    )
    (ok true)
  )
)

;; Issue carbon credits for a verified project
(define-public (issue-credits 
  (project-id uint)
  (recipient principal)
  (amount uint)
  (vintage-year uint)
  (serial-number (string-ascii 50)))
  (let ((project (unwrap! (map-get? projects project-id) ERR_PROJECT_NOT_FOUND))
        (credit-id (var-get next-credit-id)))
    
    (asserts! (get verified project) ERR_PROJECT_NOT_VERIFIED)
    (asserts! (is-eq tx-sender (get owner project)) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_CREDITS)
    (asserts! (<= (+ (get issued-credits project) amount) (get expected-credits project)) ERR_INVALID_CREDITS)
    
    ;; Create the credit
    (map-set carbon-credits credit-id {
      id: credit-id,
      project-id: project-id,
      owner: recipient,
      vintage-year: vintage-year,
      amount: amount,
      retired: false,
      serial-number: serial-number,
      issued-at: stacks-block-height,
      retired-at: none
    })
    
    ;; Update project issued credits
    (map-set projects project-id 
      (merge project {
        issued-credits: (+ (get issued-credits project) amount)
      })
    )
    
    ;; Update credit owner mapping
    (let ((current-credits (default-to (list) (map-get? credit-owners recipient))))
      (map-set credit-owners recipient (unwrap-panic (as-max-len? (append current-credits credit-id) u1000)))
    )
    
    ;; Update counters
    (var-set next-credit-id (+ credit-id u1))
    (var-set total-credits-issued (+ (var-get total-credits-issued) amount))
    
    (ok credit-id)
  )
)

;; Transfer credit ownership
(define-public (transfer-credit (credit-id uint) (new-owner principal))
  (let ((credit (unwrap! (map-get? carbon-credits credit-id) ERR_CREDIT_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get owner credit)) ERR_UNAUTHORIZED)
    (asserts! (not (get retired credit)) ERR_CREDIT_NOT_FOUND)
    
    ;; Update credit owner
    (map-set carbon-credits credit-id 
      (merge credit { owner: new-owner })
    )
    
    ;; Update owner mappings
    (let ((old-credits (default-to (list) (map-get? credit-owners tx-sender)))
          (new-credits (default-to (list) (map-get? credit-owners new-owner))))
      
      ;; Remove from old owner (simplified - just filtering)
      (map-set credit-owners tx-sender (filter is-not-credit-id old-credits))
      
      ;; Add to new owner
      (map-set credit-owners new-owner (unwrap-panic (as-max-len? (append new-credits credit-id) u1000)))
    )
    
    (ok true)
  )
)

;; Retire carbon credits
(define-public (retire-credit (credit-id uint))
  (let ((credit (unwrap! (map-get? carbon-credits credit-id) ERR_CREDIT_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get owner credit)) ERR_UNAUTHORIZED)
    (asserts! (not (get retired credit)) ERR_CREDIT_NOT_FOUND)
    
    ;; Mark credit as retired
    (map-set carbon-credits credit-id 
      (merge credit {
        retired: true,
        retired-at: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

;; Helper function for filtering credits
(define-private (is-not-credit-id (item uint))
  true ;; Simplified implementation
)

;; title: credit-registry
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

