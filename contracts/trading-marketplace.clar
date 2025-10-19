;; Trading Marketplace Smart Contract
;; Facilitates buying and selling of carbon credits

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_LISTING_NOT_FOUND (err u201))
(define-constant ERR_LISTING_ALREADY_EXISTS (err u202))
(define-constant ERR_INVALID_PRICE (err u203))
(define-constant ERR_INVALID_AMOUNT (err u204))
(define-constant ERR_INSUFFICIENT_FUNDS (err u205))
(define-constant ERR_LISTING_NOT_ACTIVE (err u206))
(define-constant ERR_CANNOT_BUY_OWN_LISTING (err u207))
(define-constant ERR_INSUFFICIENT_CREDITS (err u208))
(define-constant ERR_ORDER_NOT_FOUND (err u209))
(define-constant ERR_ORDER_ALREADY_FILLED (err u210))

;; Data Variables
(define-data-var next-listing-id uint u1)
(define-data-var next-order-id uint u1)
(define-data-var marketplace-fee-rate uint u250) ;; 2.5% = 250 basis points
(define-data-var total-volume uint u0)
(define-data-var total-fees-collected uint u0)

;; Listing Structure
(define-map listings uint {
  id: uint,
  seller: principal,
  credit-id: uint,
  price-per-credit: uint,
  amount-available: uint,
  total-amount: uint,
  active: bool,
  created-at: uint,
  expires-at: (optional uint)
})

;; Order Structure (Buy Orders)
(define-map buy-orders uint {
  id: uint,
  buyer: principal,
  max-price: uint,
  amount-wanted: uint,
  amount-filled: uint,
  active: bool,
  created-at: uint,
  expires-at: (optional uint)
})

;; Transaction History
(define-map transactions uint {
  id: uint,
  listing-id: uint,
  buyer: principal,
  seller: principal,
  credit-id: uint,
  amount: uint,
  price-per-credit: uint,
  total-price: uint,
  fee: uint,
  timestamp: uint
})

;; User listings tracking
(define-map user-listings principal (list 500 uint))

;; User orders tracking
(define-map user-orders principal (list 500 uint))

;; Active listings by credit type tracking
(define-map credit-listings uint (list 100 uint))

;; Read-only functions

;; Get listing details
(define-read-only (get-listing (listing-id uint))
  (map-get? listings listing-id)
)

;; Get order details
(define-read-only (get-order (order-id uint))
  (map-get? buy-orders order-id)
)

;; Get transaction details
(define-read-only (get-transaction (transaction-id uint))
  (map-get? transactions transaction-id)
)

;; Get listings by seller
(define-read-only (get-listings-by-seller (seller principal))
  (default-to (list) (map-get? user-listings seller))
)

;; Get orders by buyer
(define-read-only (get-orders-by-buyer (buyer principal))
  (default-to (list) (map-get? user-orders buyer))
)

;; Get listings for a specific credit
(define-read-only (get-listings-for-credit (credit-id uint))
  (default-to (list) (map-get? credit-listings credit-id))
)

;; Get marketplace statistics
(define-read-only (get-marketplace-stats)
  {
    total-volume: (var-get total-volume),
    total-fees: (var-get total-fees-collected),
    fee-rate: (var-get marketplace-fee-rate),
    active-listings: (var-get next-listing-id),
    active-orders: (var-get next-order-id)
  }
)

;; Get marketplace fee rate
(define-read-only (get-fee-rate)
  (var-get marketplace-fee-rate)
)

;; Calculate fee for a transaction
(define-read-only (calculate-fee (amount uint))
  (/ (* amount (var-get marketplace-fee-rate)) u10000)
)

;; Public functions

;; Create a sell listing
(define-public (create-listing 
  (credit-id uint)
  (price-per-credit uint)
  (amount uint)
  (expires-at (optional uint)))
  (let ((listing-id (var-get next-listing-id)))
    
    (asserts! (> price-per-credit u0) ERR_INVALID_PRICE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Create the listing
    (map-set listings listing-id {
      id: listing-id,
      seller: tx-sender,
      credit-id: credit-id,
      price-per-credit: price-per-credit,
      amount-available: amount,
      total-amount: amount,
      active: true,
      created-at: stacks-block-height,
      expires-at: expires-at
    })
    
    ;; Update seller's listings
    (let ((current-listings (default-to (list) (map-get? user-listings tx-sender))))
      (map-set user-listings tx-sender (unwrap-panic (as-max-len? (append current-listings listing-id) u500)))
    )
    
    ;; Update credit listings tracking
    (let ((current-credit-listings (default-to (list) (map-get? credit-listings credit-id))))
      (map-set credit-listings credit-id (unwrap-panic (as-max-len? (append current-credit-listings listing-id) u100)))
    )
    
    ;; Increment listing ID counter
    (var-set next-listing-id (+ listing-id u1))
    
    (ok listing-id)
  )
)

;; Create a buy order
(define-public (create-buy-order 
  (max-price uint)
  (amount uint)
  (expires-at (optional uint)))
  (let ((order-id (var-get next-order-id)))
    
    (asserts! (> max-price u0) ERR_INVALID_PRICE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Create the buy order
    (map-set buy-orders order-id {
      id: order-id,
      buyer: tx-sender,
      max-price: max-price,
      amount-wanted: amount,
      amount-filled: u0,
      active: true,
      created-at: stacks-block-height,
      expires-at: expires-at
    })
    
    ;; Update buyer's orders
    (let ((current-orders (default-to (list) (map-get? user-orders tx-sender))))
      (map-set user-orders tx-sender (unwrap-panic (as-max-len? (append current-orders order-id) u500)))
    )
    
    ;; Increment order ID counter
    (var-set next-order-id (+ order-id u1))
    
    (ok order-id)
  )
)

;; Execute a purchase from a listing
(define-public (buy-from-listing (listing-id uint) (amount uint))
  (let ((listing (unwrap! (map-get? listings listing-id) ERR_LISTING_NOT_FOUND))
        (total-price (* amount (get price-per-credit listing)))
        (fee (calculate-fee total-price))
        (seller-amount (- total-price fee)))
    
    (asserts! (get active listing) ERR_LISTING_NOT_ACTIVE)
    (asserts! (not (is-eq tx-sender (get seller listing))) ERR_CANNOT_BUY_OWN_LISTING)
    (asserts! (<= amount (get amount-available listing)) ERR_INSUFFICIENT_CREDITS)
    (asserts! (>= (stx-get-balance tx-sender) total-price) ERR_INSUFFICIENT_FUNDS)
    
    ;; Transfer STX from buyer to seller (minus fees)
    (try! (stx-transfer? seller-amount tx-sender (get seller listing)))
    
    ;; Transfer fees to contract owner
    (if (> fee u0)
      (try! (stx-transfer? fee tx-sender CONTRACT_OWNER))
      true
    )
    
    ;; Update listing availability
    (let ((new-available (- (get amount-available listing) amount)))
      (map-set listings listing-id 
        (merge listing {
          amount-available: new-available,
          active: (> new-available u0)
        })
      )
    )
    
    ;; Record transaction
    (let ((transaction-id (var-get next-listing-id))) ;; Reuse counter for simplicity
      (map-set transactions transaction-id {
        id: transaction-id,
        listing-id: listing-id,
        buyer: tx-sender,
        seller: (get seller listing),
        credit-id: (get credit-id listing),
        amount: amount,
        price-per-credit: (get price-per-credit listing),
        total-price: total-price,
        fee: fee,
        timestamp: stacks-block-height
      })
    )
    
    ;; Update marketplace statistics
    (var-set total-volume (+ (var-get total-volume) total-price))
    (var-set total-fees-collected (+ (var-get total-fees-collected) fee))
    
    (ok true)
  )
)

;; Cancel a listing
(define-public (cancel-listing (listing-id uint))
  (let ((listing (unwrap! (map-get? listings listing-id) ERR_LISTING_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get seller listing)) ERR_UNAUTHORIZED)
    (asserts! (get active listing) ERR_LISTING_NOT_ACTIVE)
    
    ;; Deactivate the listing
    (map-set listings listing-id 
      (merge listing { active: false })
    )
    
    (ok true)
  )
)

;; Cancel a buy order
(define-public (cancel-order (order-id uint))
  (let ((order (unwrap! (map-get? buy-orders order-id) ERR_ORDER_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get buyer order)) ERR_UNAUTHORIZED)
    (asserts! (get active order) ERR_ORDER_NOT_FOUND)
    
    ;; Deactivate the order
    (map-set buy-orders order-id 
      (merge order { active: false })
    )
    
    (ok true)
  )
)

;; Update marketplace fee rate (only contract owner)
(define-public (update-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= new-rate u1000) ERR_INVALID_AMOUNT) ;; Max 10%
    (var-set marketplace-fee-rate new-rate)
    (ok true)
  )
)

;; Withdraw collected fees (only contract owner)
(define-public (withdraw-fees (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= amount (stx-get-balance (as-contract tx-sender))) ERR_INSUFFICIENT_FUNDS)
    (as-contract (stx-transfer? amount tx-sender recipient))
  )
)

;; Match buy order with existing listings (simplified matching)
(define-public (match-order (order-id uint) (listing-id uint) (amount uint))
  (let ((order (unwrap! (map-get? buy-orders order-id) ERR_ORDER_NOT_FOUND))
        (listing (unwrap! (map-get? listings listing-id) ERR_LISTING_NOT_FOUND)))
    
    (asserts! (get active order) ERR_ORDER_NOT_FOUND)
    (asserts! (get active listing) ERR_LISTING_NOT_ACTIVE)
    (asserts! (is-eq tx-sender (get buyer order)) ERR_UNAUTHORIZED)
    (asserts! (<= (get price-per-credit listing) (get max-price order)) ERR_INVALID_PRICE)
    (asserts! (<= amount (get amount-available listing)) ERR_INSUFFICIENT_CREDITS)
    (asserts! (<= amount (- (get amount-wanted order) (get amount-filled order))) ERR_INVALID_AMOUNT)
    
    ;; Execute the trade (similar to buy-from-listing)
    (let ((total-price (* amount (get price-per-credit listing)))
          (fee (calculate-fee total-price))
          (seller-amount (- total-price fee)))
      
      ;; Transfer payment
      (try! (stx-transfer? seller-amount tx-sender (get seller listing)))
      
      ;; Transfer fees
      (if (> fee u0)
        (try! (stx-transfer? fee tx-sender CONTRACT_OWNER))
        true
      )
      
      ;; Update order
      (map-set buy-orders order-id 
        (merge order {
          amount-filled: (+ (get amount-filled order) amount),
          active: (< (+ (get amount-filled order) amount) (get amount-wanted order))
        })
      )
      
      ;; Update listing
      (let ((new-available (- (get amount-available listing) amount)))
        (map-set listings listing-id 
          (merge listing {
            amount-available: new-available,
            active: (> new-available u0)
          })
        )
      )
      
      ;; Update statistics
      (var-set total-volume (+ (var-get total-volume) total-price))
      (var-set total-fees-collected (+ (var-get total-fees-collected) fee))
      
      (ok true)
    )
  )
)

;; title: trading-marketplace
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

