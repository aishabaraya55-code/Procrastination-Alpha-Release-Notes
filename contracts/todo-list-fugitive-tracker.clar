;; Todo List Fugitive Tracker
;; Flags tasks that keep escaping into next week's backlog

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-already-captured (err u203))
(define-constant err-unauthorized (err u204))

;; Fugitive status levels
(define-constant status-first-timer u1)
(define-constant status-repeat-fugitive u2)
(define-constant status-chronic-evader u3)
(define-constant status-captured u4)

;; Data Variables
(define-data-var total-tasks uint u0)
(define-data-var total-fugitives uint u0)
(define-data-var total-captured uint u0)
(define-data-var task-counter uint u0)

;; Data Maps
(define-map tasks
  { task-id: uint }
  {
    user: principal,
    title: (string-ascii 200),
    description: (string-ascii 500),
    original-deadline: uint,
    current-deadline: uint,
    created-at: uint,
    escape-count: uint,
    fugitive-status: uint,
    captured: bool,
    captured-at: (optional uint),
    priority: uint
  }
)

(define-map escape-history
  { task-id: uint, escape-number: uint }
  {
    old-deadline: uint,
    new-deadline: uint,
    excuse: (string-ascii 300),
    escaped-at: uint,
    time-period: (string-ascii 50)
  }
)

(define-map user-stats
  { user: principal }
  {
    total-tasks: uint,
    active-fugitives: uint,
    captured-tasks: uint,
    chronic-evaders: uint,
    average-escape-count: uint,
    last-capture: (optional uint)
  }
)

(define-map weekly-backlog
  { user: principal, week: uint }
  {
    task-ids: (list 50 uint),
    fugitive-count: uint
  }
)

(define-map priority-levels
  { task-id: uint }
  {
    original-priority: uint,
    current-priority: uint,
    escalation-count: uint,
    last-escalated: uint
  }
)

;; Private Functions

(define-private (determine-fugitive-status (escape-count uint))
  (if (<= escape-count u1)
    status-first-timer
    (if (<= escape-count u5)
      status-repeat-fugitive
      status-chronic-evader
    )
  )
)

(define-private (calculate-priority-escalation (escape-count uint) (original-priority uint))
  (let
    (
      (escalation-factor (/ escape-count u2))
      (new-priority (+ original-priority escalation-factor))
    )
    (if (> new-priority u10) u10 new-priority)
  )
)

(define-private (get-current-week)
  (/ stacks-block-height u1008) ;; Approximately 1 week in blocks
)

;; Public Functions

;; Create a new task
(define-public (create-task (title (string-ascii 200)) (description (string-ascii 500)) (deadline uint) (priority uint))
  (let
    (
      (new-task-id (+ (var-get task-counter) u1))
    )
    (asserts! (> deadline stacks-block-height) err-invalid-input)
    (asserts! (<= priority u10) err-invalid-input)
    (map-set tasks
      { task-id: new-task-id }
      {
        user: tx-sender,
        title: title,
        description: description,
        original-deadline: deadline,
        current-deadline: deadline,
        created-at: stacks-block-height,
        escape-count: u0,
        fugitive-status: status-first-timer,
        captured: false,
        captured-at: none,
        priority: priority
      }
    )
    (map-set priority-levels
      { task-id: new-task-id }
      {
        original-priority: priority,
        current-priority: priority,
        escalation-count: u0,
        last-escalated: stacks-block-height
      }
    )
    (var-set task-counter new-task-id)
    (var-set total-tasks (+ (var-get total-tasks) u1))
    ;; Update user stats
    (match (map-get? user-stats { user: tx-sender })
      stats (map-set user-stats
        { user: tx-sender }
        (merge stats { total-tasks: (+ (get total-tasks stats) u1) })
      )
      (map-set user-stats
        { user: tx-sender }
        {
          total-tasks: u1,
          active-fugitives: u0,
          captured-tasks: u0,
          chronic-evaders: u0,
          average-escape-count: u0,
          last-capture: none
        }
      )
    )
    (ok new-task-id)
  )
)

;; Record a task escape (postponement)
(define-public (record-escape (task-id uint) (new-deadline uint) (excuse (string-ascii 300)) (time-period (string-ascii 50)))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
      (new-escape-count (+ (get escape-count task) u1))
      (new-status (determine-fugitive-status new-escape-count))
      (old-priority (get priority task))
      (new-priority (calculate-priority-escalation new-escape-count old-priority))
    )
    (asserts! (is-eq tx-sender (get user task)) err-unauthorized)
    (asserts! (is-eq (get captured task) false) err-already-captured)
    (asserts! (> new-deadline (get current-deadline task)) err-invalid-input)
    ;; Record escape in history
    (map-set escape-history
      { task-id: task-id, escape-number: new-escape-count }
      {
        old-deadline: (get current-deadline task),
        new-deadline: new-deadline,
        excuse: excuse,
        escaped-at: stacks-block-height,
        time-period: time-period
      }
    )
    ;; Update task
    (map-set tasks
      { task-id: task-id }
      (merge task {
        current-deadline: new-deadline,
        escape-count: new-escape-count,
        fugitive-status: new-status,
        priority: new-priority
      })
    )
    ;; Update priority levels
    (match (map-get? priority-levels { task-id: task-id })
      prio (map-set priority-levels
        { task-id: task-id }
        {
          original-priority: (get original-priority prio),
          current-priority: new-priority,
          escalation-count: (+ (get escalation-count prio) u1),
          last-escalated: stacks-block-height
        }
      )
      true
    )
    ;; Update fugitive counter
    (if (is-eq new-escape-count u1)
      (var-set total-fugitives (+ (var-get total-fugitives) u1))
      true
    )
    ;; Update user stats
    (match (map-get? user-stats { user: tx-sender })
      stats (map-set user-stats
        { user: tx-sender }
        (merge stats {
          active-fugitives: (if (is-eq new-escape-count u1) (+ (get active-fugitives stats) u1) (get active-fugitives stats)),
          chronic-evaders: (if (is-eq new-status status-chronic-evader) (+ (get chronic-evaders stats) u1) (get chronic-evaders stats))
        })
      )
      true
    )
    (ok { escape-count: new-escape-count, new-status: new-status, new-priority: new-priority })
  )
)

;; Capture a task (mark as complete)
(define-public (capture-task (task-id uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get user task)) err-unauthorized)
    (asserts! (is-eq (get captured task) false) err-already-captured)
    (map-set tasks
      { task-id: task-id }
      (merge task {
        captured: true,
        captured-at: (some stacks-block-height),
        fugitive-status: status-captured
      })
    )
    (var-set total-captured (+ (var-get total-captured) u1))
    ;; Update user stats
    (match (map-get? user-stats { user: tx-sender })
      stats (map-set user-stats
        { user: tx-sender }
        (merge stats {
          captured-tasks: (+ (get captured-tasks stats) u1),
          active-fugitives: (if (> (get active-fugitives stats) u0) (- (get active-fugitives stats) u1) u0),
          last-capture: (some stacks-block-height)
        })
      )
      true
    )
    (ok true)
  )
)

;; Flag chronic evaders
(define-public (flag-chronic-evader (task-id uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
    )
    (asserts! (>= (get escape-count task) u6) err-invalid-input)
    (map-set tasks
      { task-id: task-id }
      (merge task { fugitive-status: status-chronic-evader })
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-task (task-id uint))
  (map-get? tasks { task-id: task-id })
)

(define-read-only (get-escape-record (task-id uint) (escape-number uint))
  (map-get? escape-history { task-id: task-id, escape-number: escape-number })
)

(define-read-only (get-user-stats (user principal))
  (map-get? user-stats { user: user })
)

(define-read-only (get-priority-info (task-id uint))
  (map-get? priority-levels { task-id: task-id })
)

(define-read-only (get-weekly-backlog (user principal) (week uint))
  (map-get? weekly-backlog { user: user, week: week })
)

(define-read-only (get-total-tasks)
  (var-get total-tasks)
)

(define-read-only (get-total-fugitives)
  (var-get total-fugitives)
)

(define-read-only (get-total-captured)
  (var-get total-captured)
)

(define-read-only (get-task-counter)
  (var-get task-counter)
)

(define-read-only (is-chronic-evader (task-id uint))
  (match (map-get? tasks { task-id: task-id })
    task (ok (is-eq (get fugitive-status task) status-chronic-evader))
    err-not-found
  )
)

(define-read-only (get-capture-rate (user principal))
  (match (map-get? user-stats { user: user })
    stats (if (> (get total-tasks stats) u0)
      (ok (/ (* (get captured-tasks stats) u100) (get total-tasks stats)))
      (ok u0)
    )
    (ok u0)
  )
)

;; title: todo-list-fugitive-tracker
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

