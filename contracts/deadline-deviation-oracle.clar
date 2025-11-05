;; Deadline Deviation Oracle
;; Predicts the exact moment you'll start based on snack inventory

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-input (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-unauthorized (err u104))

;; Snack types and their productivity multipliers
(define-constant snack-coffee u150)
(define-constant snack-energy-drink u200)
(define-constant snack-chocolate u80)
(define-constant snack-chips u50)
(define-constant snack-fruit u120)
(define-constant snack-water u100)

;; Data Variables
(define-data-var total-predictions uint u0)
(define-data-var total-accuracy-score uint u0)
(define-data-var prediction-counter uint u0)

;; Data Maps
(define-map snack-inventory
  { user: principal }
  {
    coffee: uint,
    energy-drink: uint,
    chocolate: uint,
    chips: uint,
    fruit: uint,
    water: uint,
    last-updated: uint
  }
)

(define-map predictions
  { prediction-id: uint }
  {
    user: principal,
    task-name: (string-ascii 100),
    deadline: uint,
    predicted-start: uint,
    actual-start: (optional uint),
    snack-score: uint,
    confidence: uint,
    created-at: uint,
    completed: bool
  }
)

(define-map user-prediction-history
  { user: principal }
  {
    total-predictions: uint,
    accurate-predictions: uint,
    average-deviation: uint,
    last-prediction-id: uint
  }
)

(define-map deviation-records
  { prediction-id: uint }
  {
    deviation-minutes: uint,
    accuracy-percentage: uint,
    recorded-at: uint
  }
)

;; Private Functions
(define-private (calculate-snack-score (coffee uint) (energy uint) (chocolate uint) (chips uint) (fruit uint) (water uint))
  (let
    (
      (coffee-score (* coffee snack-coffee))
      (energy-score (* energy snack-energy-drink))
      (chocolate-score (* chocolate snack-chocolate))
      (chips-score (* chips snack-chips))
      (fruit-score (* fruit snack-fruit))
      (water-score (* water snack-water))
    )
    (/ (+ coffee-score energy-score chocolate-score chips-score fruit-score water-score) u100)
  )
)

(define-private (calculate-predicted-start (deadline uint) (snack-score uint))
  (let
    (
      (current-block stacks-block-height)
      (time-until-deadline (if (> deadline current-block) (- deadline current-block) u0))
      (procrastination-factor (if (> snack-score u500) u80 (if (> snack-score u300) u60 u40)))
      (delay-blocks (/ (* time-until-deadline procrastination-factor) u100))
    )
    (+ current-block delay-blocks)
  )
)

(define-private (calculate-confidence (snack-score uint))
  (if (> snack-score u500)
    u95
    (if (> snack-score u300)
      u75
      (if (> snack-score u150)
        u60
        u40
      )
    )
  )
)

;; Public Functions

;; Update snack inventory for a user
(define-public (update-snack-inventory (coffee uint) (energy uint) (chocolate uint) (chips uint) (fruit uint) (water uint))
  (begin
    (map-set snack-inventory
      { user: tx-sender }
      {
        coffee: coffee,
        energy-drink: energy,
        chocolate: chocolate,
        chips: chips,
        fruit: fruit,
        water: water,
        last-updated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Create a new prediction based on current snack inventory
(define-public (create-prediction (task-name (string-ascii 100)) (deadline uint))
  (let
    (
      (inventory (default-to 
        { coffee: u0, energy-drink: u0, chocolate: u0, chips: u0, fruit: u0, water: u0, last-updated: u0 }
        (map-get? snack-inventory { user: tx-sender })
      ))
      (snack-score (calculate-snack-score 
        (get coffee inventory)
        (get energy-drink inventory)
        (get chocolate inventory)
        (get chips inventory)
        (get fruit inventory)
        (get water inventory)
      ))
      (predicted-start (calculate-predicted-start deadline snack-score))
      (confidence (calculate-confidence snack-score))
      (new-prediction-id (+ (var-get prediction-counter) u1))
    )
    (asserts! (> deadline stacks-block-height) err-invalid-input)
    (map-set predictions
      { prediction-id: new-prediction-id }
      {
        user: tx-sender,
        task-name: task-name,
        deadline: deadline,
        predicted-start: predicted-start,
        actual-start: none,
        snack-score: snack-score,
        confidence: confidence,
        created-at: stacks-block-height,
        completed: false
      }
    )
    (var-set prediction-counter new-prediction-id)
    (var-set total-predictions (+ (var-get total-predictions) u1))
    ;; Update user history
    (match (map-get? user-prediction-history { user: tx-sender })
      history (map-set user-prediction-history
        { user: tx-sender }
        {
          total-predictions: (+ (get total-predictions history) u1),
          accurate-predictions: (get accurate-predictions history),
          average-deviation: (get average-deviation history),
          last-prediction-id: new-prediction-id
        }
      )
      (map-set user-prediction-history
        { user: tx-sender }
        {
          total-predictions: u1,
          accurate-predictions: u0,
          average-deviation: u0,
          last-prediction-id: new-prediction-id
        }
      )
    )
    (ok new-prediction-id)
  )
)

;; Record actual start time and calculate deviation
(define-public (record-actual-start (prediction-id uint))
  (let
    (
      (prediction (unwrap! (map-get? predictions { prediction-id: prediction-id }) err-not-found))
      (predicted-start (get predicted-start prediction))
      (current-block stacks-block-height)
      (deviation (if (> current-block predicted-start) 
        (- current-block predicted-start) 
        (- predicted-start current-block)
      ))
      (accuracy (if (< deviation u100) 
        (- u100 (/ (* deviation u100) u100)) 
        u0
      ))
    )
    (asserts! (is-eq tx-sender (get user prediction)) err-unauthorized)
    (asserts! (is-eq (get completed prediction) false) err-invalid-input)
    (map-set predictions
      { prediction-id: prediction-id }
      (merge prediction { actual-start: (some stacks-block-height), completed: true })
    )
    (map-set deviation-records
      { prediction-id: prediction-id }
      {
        deviation-minutes: deviation,
        accuracy-percentage: accuracy,
        recorded-at: stacks-block-height
      }
    )
    (var-set total-accuracy-score (+ (var-get total-accuracy-score) accuracy))
    ;; Update user history
    (match (map-get? user-prediction-history { user: tx-sender })
      history (map-set user-prediction-history
        { user: tx-sender }
        (merge history {
          accurate-predictions: (if (> accuracy u70) (+ (get accurate-predictions history) u1) (get accurate-predictions history)),
          average-deviation: (/ (+ (* (get average-deviation history) (get total-predictions history)) deviation) (+ (get total-predictions history) u1))
        })
      )
      true
    )
    (ok { deviation: deviation, accuracy: accuracy })
  )
)

;; Read-only functions

(define-read-only (get-snack-inventory (user principal))
  (map-get? snack-inventory { user: user })
)

(define-read-only (get-prediction (prediction-id uint))
  (map-get? predictions { prediction-id: prediction-id })
)

(define-read-only (get-user-history (user principal))
  (map-get? user-prediction-history { user: user })
)

(define-read-only (get-deviation-record (prediction-id uint))
  (map-get? deviation-records { prediction-id: prediction-id })
)

(define-read-only (get-total-predictions)
  (var-get total-predictions)
)

(define-read-only (get-average-accuracy)
  (if (> (var-get total-predictions) u0)
    (ok (/ (var-get total-accuracy-score) (var-get total-predictions)))
    (ok u0)
  )
)

(define-read-only (get-prediction-counter)
  (var-get prediction-counter)
)

;; title: deadline-deviation-oracle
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

