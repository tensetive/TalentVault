;; TalentVault - Creative Talent Selection Protocol
;; Reputation-weighted voting for performance opportunity allocation
;; Written in Clarity 2+ for the Stacks blockchain

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-ALREADY-REGISTERED    (err u101))
(define-constant ERR-NOT-REGISTERED        (err u102))
(define-constant ERR-OPPORTUNITY-NOT-FOUND (err u103))
(define-constant ERR-ALREADY-VOTED         (err u104))
(define-constant ERR-VOTING-CLOSED         (err u105))
(define-constant ERR-VOTING-OPEN           (err u106))
(define-constant ERR-INVALID-SCORE         (err u107))
(define-constant ERR-ZERO-REPUTATION       (err u108))
(define-constant ERR-OPPORTUNITY-FULL      (err u109))
(define-constant ERR-ALREADY-SELECTED      (err u110))
(define-constant ERR-NOT-SELECTED          (err u111))
(define-constant ERR-INVALID-PARAM         (err u112))
(define-constant ERR-OPPORTUNITY-INACTIVE  (err u113))

;; Reputation tiers
(define-constant TIER-BRONZE   u1)
(define-constant TIER-SILVER   u2)
(define-constant TIER-GOLD     u3)
(define-constant TIER-PLATINUM u4)

;; Reputation thresholds
(define-constant BRONZE-THRESHOLD   u100)
(define-constant SILVER-THRESHOLD   u500)
(define-constant GOLD-THRESHOLD     u1500)
(define-constant PLATINUM-THRESHOLD u5000)

;; Vote weight multipliers (scaled x10 to avoid fractions)
;; Bronze=1.0x, Silver=1.5x, Gold=2.5x, Platinum=4.0x
(define-constant BRONZE-WEIGHT   u10)
(define-constant SILVER-WEIGHT   u15)
(define-constant GOLD-WEIGHT     u25)
(define-constant PLATINUM-WEIGHT u40)

(define-constant MAX-SCORE   u100)
(define-constant SCORE-SCALE u10)   ;; weights are scaled x10

;; Reputation reward amounts
(define-constant REP-REGISTER         u100)
(define-constant REP-SUBMIT-PORTFOLIO u50)
(define-constant REP-VOTED-ON         u20)
(define-constant REP-SELECTED         u200)
(define-constant REP-COMPLETED        u300)
(define-constant REP-VOTE-CAST        u10)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-opportunity-id uint u1)
(define-data-var next-portfolio-id   uint u1)
(define-data-var total-talent-count  uint u0)
(define-data-var total-opportunities uint u0)

;; ============================================================
;; DATA MAPS
;; ============================================================

(define-map talents
  { talent: principal }
  {
    display-name:            (string-ascii 64),
    specialty:               (string-ascii 64),
    reputation:              uint,
    tier:                    uint,
    portfolio-count:         uint,
    opportunities-won:       uint,
    opportunities-completed: uint,
    registered-at:           uint,
    active:                  bool
  }
)

(define-map portfolios
  { portfolio-id: uint }
  {
    talent:         principal,
    title:          (string-ascii 128),
    description:    (string-ascii 512),
    category:       (string-ascii 64),
    media-hash:     (string-ascii 64),
    submitted-at:   uint,
    total-votes:    uint,
    weighted-score: uint
  }
)

(define-map talent-portfolio-index
  { talent: principal, index: uint }
  { portfolio-id: uint }
)

(define-map opportunities
  { opportunity-id: uint }
  {
    creator:            principal,
    title:              (string-ascii 128),
    description:        (string-ascii 512),
    category:           (string-ascii 64),
    max-selections:     uint,
    current-selections: uint,
    vote-open-height:   uint,
    vote-close-height:  uint,
    active:             bool,
    finalized:          bool
  }
)

(define-map applications
  { opportunity-id: uint, talent: principal }
  {
    portfolio-id:   uint,
    applied-at:     uint,
    weighted-score: uint,
    vote-count:     uint,
    selected:       bool
  }
)

(define-map opportunity-applicants
  { opportunity-id: uint, index: uint }
  { talent: principal }
)

(define-map opportunity-applicant-count
  { opportunity-id: uint }
  { count: uint }
)

(define-map votes
  { opportunity-id: uint, voter: principal, talent: principal }
  {
    score:          uint,
    weighted-score: uint,
    voted-at:       uint
  }
)

;; Deduplication guard: one vote per voter per talent per opportunity
(define-map voter-opportunity-votes
  { opportunity-id: uint, voter: principal, talent: principal }
  { voted: bool }
)

(define-map curators
  { curator: principal }
  { active: bool, added-at: uint }
)

(define-map selections
  { opportunity-id: uint, talent: principal }
  {
    selected-at:  uint,
    completed:    bool,
    completed-at: uint
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (get-tier (rep uint))
  (if (>= rep PLATINUM-THRESHOLD)
    TIER-PLATINUM
    (if (>= rep GOLD-THRESHOLD)
      TIER-GOLD
      (if (>= rep SILVER-THRESHOLD)
        TIER-SILVER
        TIER-BRONZE
      )
    )
  )
)

(define-private (get-weight (rep uint))
  (if (>= rep PLATINUM-THRESHOLD)
    PLATINUM-WEIGHT
    (if (>= rep GOLD-THRESHOLD)
      GOLD-WEIGHT
      (if (>= rep SILVER-THRESHOLD)
        SILVER-WEIGHT
        BRONZE-WEIGHT
      )
    )
  )
)

(define-private (is-curator-or-owner (caller principal))
  (or
    (is-eq caller CONTRACT-OWNER)
    (match (map-get? curators { curator: caller })
      entry (get active entry)
      false
    )
  )
)

(define-private (update-talent-reputation (talent principal) (delta uint) (add bool))
  (match (map-get? talents { talent: talent })
    profile
      (let
        (
          (old-rep (get reputation profile))
          (new-rep
            (if add
              (+ old-rep delta)
              (if (>= old-rep delta) (- old-rep delta) u0)
            )
          )
          (new-tier (get-tier new-rep))
        )
        (map-set talents { talent: talent }
          (merge profile { reputation: new-rep, tier: new-tier })
        )
        true
      )
    false
  )
)

;; ============================================================
;; TALENT REGISTRATION
;; ============================================================

(define-public (register-talent
    (display-name (string-ascii 64))
    (specialty    (string-ascii 64)))
  (begin
    (asserts! (> (len display-name) u0) ERR-INVALID-PARAM)
    (asserts! (> (len specialty) u0)    ERR-INVALID-PARAM)
    (asserts! (is-none (map-get? talents { talent: tx-sender })) ERR-ALREADY-REGISTERED)
    (map-set talents { talent: tx-sender }
      {
        display-name:            display-name,
        specialty:               specialty,
        reputation:              REP-REGISTER,
        tier:                    (get-tier REP-REGISTER),
        portfolio-count:         u0,
        opportunities-won:       u0,
        opportunities-completed: u0,
        registered-at:           stacks-block-height,
        active:                  true
      }
    )
    (var-set total-talent-count (+ (var-get total-talent-count) u1))
    (ok true)
  )
)

(define-public (update-talent-profile
    (display-name (string-ascii 64))
    (specialty    (string-ascii 64)))
  (match (map-get? talents { talent: tx-sender })
    profile
      (begin
        (asserts! (> (len display-name) u0) ERR-INVALID-PARAM)
        (map-set talents { talent: tx-sender }
          (merge profile { display-name: display-name, specialty: specialty })
        )
        (ok true)
      )
    ERR-NOT-REGISTERED
  )
)

(define-public (deactivate-talent)
  (match (map-get? talents { talent: tx-sender })
    profile
      (begin
        (map-set talents { talent: tx-sender } (merge profile { active: false }))
        (ok true)
      )
    ERR-NOT-REGISTERED
  )
)

;; ============================================================
;; PORTFOLIO MANAGEMENT
;; ============================================================

(define-public (submit-portfolio
    (title       (string-ascii 128))
    (description (string-ascii 512))
    (category    (string-ascii 64))
    (media-hash  (string-ascii 64)))
  (let
    (
      (pid     (var-get next-portfolio-id))
      (profile (unwrap! (map-get? talents { talent: tx-sender }) ERR-NOT-REGISTERED))
      (p-index (get portfolio-count profile))
    )
    (asserts! (get active profile)    ERR-NOT-AUTHORIZED)
    (asserts! (> (len title) u0)      ERR-INVALID-PARAM)
    (asserts! (> (len media-hash) u0) ERR-INVALID-PARAM)
    (map-set portfolios { portfolio-id: pid }
      {
        talent:         tx-sender,
        title:          title,
        description:    description,
        category:       category,
        media-hash:     media-hash,
        submitted-at:   stacks-block-height,
        total-votes:    u0,
        weighted-score: u0
      }
    )
    (map-set talent-portfolio-index
      { talent: tx-sender, index: p-index }
      { portfolio-id: pid }
    )
    (map-set talents { talent: tx-sender }
      (merge profile { portfolio-count: (+ p-index u1) })
    )
    (var-set next-portfolio-id (+ pid u1))
    (update-talent-reputation tx-sender REP-SUBMIT-PORTFOLIO true)
    (ok pid)
  )
)

;; ============================================================
;; CURATOR MANAGEMENT
;; ============================================================

(define-public (add-curator (curator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set curators { curator: curator }
      { active: true, added-at: stacks-block-height }
    )
    (ok true)
  )
)

(define-public (remove-curator (curator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (match (map-get? curators { curator: curator })
      entry
        (begin
          (map-set curators { curator: curator } (merge entry { active: false }))
          (ok true)
        )
      ERR-NOT-AUTHORIZED
    )
  )
)

;; ============================================================
;; OPPORTUNITY MANAGEMENT
;; ============================================================

(define-public (create-opportunity
    (title             (string-ascii 128))
    (description       (string-ascii 512))
    (category          (string-ascii 64))
    (max-selections    uint)
    (vote-open-height  uint)
    (vote-close-height uint))
  (let
    (
      (oid (var-get next-opportunity-id))
    )
    (asserts! (is-curator-or-owner tx-sender)              ERR-NOT-AUTHORIZED)
    (asserts! (> (len title) u0)                           ERR-INVALID-PARAM)
    (asserts! (> max-selections u0)                        ERR-INVALID-PARAM)
    (asserts! (> vote-open-height stacks-block-height)     ERR-INVALID-PARAM)
    (asserts! (> vote-close-height vote-open-height)       ERR-INVALID-PARAM)
    (map-set opportunities { opportunity-id: oid }
      {
        creator:            tx-sender,
        title:              title,
        description:        description,
        category:           category,
        max-selections:     max-selections,
        current-selections: u0,
        vote-open-height:   vote-open-height,
        vote-close-height:  vote-close-height,
        active:             true,
        finalized:          false
      }
    )
    (map-set opportunity-applicant-count { opportunity-id: oid } { count: u0 })
    (var-set next-opportunity-id  (+ oid u1))
    (var-set total-opportunities  (+ (var-get total-opportunities) u1))
    (ok oid)
  )
)

(define-public (cancel-opportunity (opportunity-id uint))
  (let
    (
      (opp (unwrap! (map-get? opportunities { opportunity-id: opportunity-id }) ERR-OPPORTUNITY-NOT-FOUND))
    )
    (asserts!
      (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender (get creator opp)))
      ERR-NOT-AUTHORIZED
    )
    (asserts! (not (get finalized opp)) ERR-VOTING-CLOSED)
    (map-set opportunities { opportunity-id: opportunity-id }
      (merge opp { active: false })
    )
    (ok true)
  )
)

;; ============================================================
;; APPLICATIONS
;; ============================================================

;; Talent submits an application before voting opens.
;; The application cites one of the talent's portfolios.
(define-public (apply-to-opportunity
    (opportunity-id uint)
    (portfolio-id   uint))
  (let
    (
      (opp       (unwrap! (map-get? opportunities { opportunity-id: opportunity-id }) ERR-OPPORTUNITY-NOT-FOUND))
      (profile   (unwrap! (map-get? talents { talent: tx-sender }) ERR-NOT-REGISTERED))
      (portfolio (unwrap! (map-get? portfolios { portfolio-id: portfolio-id }) ERR-INVALID-PARAM))
      (app-count (default-to { count: u0 }
                   (map-get? opportunity-applicant-count { opportunity-id: opportunity-id })))
    )
    (asserts! (get active opp)                                          ERR-OPPORTUNITY-INACTIVE)
    (asserts! (get active profile)                                      ERR-NOT-AUTHORIZED)
    ;; Must apply before voting window opens
    (asserts! (< stacks-block-height (get vote-open-height opp))        ERR-VOTING-OPEN)
    ;; Portfolio must belong to the caller
    (asserts! (is-eq (get talent portfolio) tx-sender)                  ERR-NOT-AUTHORIZED)
    ;; No duplicate applications
    (asserts!
      (is-none (map-get? applications { opportunity-id: opportunity-id, talent: tx-sender }))
      ERR-ALREADY-SELECTED
    )
    (let
      (
        (idx (get count app-count))
      )
      (map-set applications
        { opportunity-id: opportunity-id, talent: tx-sender }
        {
          portfolio-id:   portfolio-id,
          applied-at:     stacks-block-height,
          weighted-score: u0,
          vote-count:     u0,
          selected:       false
        }
      )
      (map-set opportunity-applicants
        { opportunity-id: opportunity-id, index: idx }
        { talent: tx-sender }
      )
      (map-set opportunity-applicant-count
        { opportunity-id: opportunity-id }
        { count: (+ idx u1) }
      )
      (ok true)
    )
  )
)

;; ============================================================
;; REPUTATION-WEIGHTED VOTING
;; ============================================================

;; Cast a reputation-weighted vote on an applicant.
;; - score: 1..100
;; - effective weighted-score = score * voter_weight / SCORE-SCALE
;; - Higher-tier voters carry more weight automatically.
;; - One vote per voter per talent per opportunity. No self-voting.
(define-public (cast-vote
    (opportunity-id uint)
    (talent         principal)
    (score          uint))
  (let
    (
      (opp           (unwrap! (map-get? opportunities { opportunity-id: opportunity-id }) ERR-OPPORTUNITY-NOT-FOUND))
      (voter-profile (unwrap! (map-get? talents { talent: tx-sender }) ERR-NOT-REGISTERED))
      (app           (unwrap!
                       (map-get? applications { opportunity-id: opportunity-id, talent: talent })
                       ERR-NOT-REGISTERED))
    )
    (asserts! (get active opp)                                         ERR-OPPORTUNITY-INACTIVE)
    (asserts! (get active voter-profile)                               ERR-NOT-AUTHORIZED)
    ;; No self-voting
    (asserts! (not (is-eq tx-sender talent))                           ERR-NOT-AUTHORIZED)
    ;; Voting window enforcement
    (asserts! (>= stacks-block-height (get vote-open-height opp))      ERR-VOTING-CLOSED)
    (asserts! (<  stacks-block-height (get vote-close-height opp))     ERR-VOTING-CLOSED)
    ;; Score must be in range 1..100
    (asserts! (and (>= score u1) (<= score MAX-SCORE))                 ERR-INVALID-SCORE)
    ;; Deduplication check
    (asserts!
      (is-none (map-get? voter-opportunity-votes
        { opportunity-id: opportunity-id, voter: tx-sender, talent: talent }))
      ERR-ALREADY-VOTED
    )
    (let
      (
        (voter-rep (get reputation voter-profile))
        (weight    (get-weight voter-rep))
        (w-score   (/ (* score weight) SCORE-SCALE))
      )
      (map-set votes
        { opportunity-id: opportunity-id, voter: tx-sender, talent: talent }
        {
          score:          score,
          weighted-score: w-score,
          voted-at:       stacks-block-height
        }
      )
      (map-set voter-opportunity-votes
        { opportunity-id: opportunity-id, voter: tx-sender, talent: talent }
        { voted: true }
      )
      (map-set applications
        { opportunity-id: opportunity-id, talent: talent }
        (merge app
          {
            weighted-score: (+ (get weighted-score app) w-score),
            vote-count:     (+ (get vote-count app) u1)
          }
        )
      )
      ;; Give REP-VOTED-ON to the talent being voted on
      (update-talent-reputation talent REP-VOTED-ON true)
      ;; Give REP-VOTE-CAST to the voter for participation
      (update-talent-reputation tx-sender REP-VOTE-CAST true)
      (ok w-score)
    )
  )
)

;; ============================================================
;; SELECTION AND FINALIZATION
;; ============================================================

;; Curator or owner selects a talent after voting closes.
;; Weighted scores inform but do not automatically determine selection,
;; allowing curators to apply artistic judgment.
(define-public (select-talent
    (opportunity-id uint)
    (talent         principal))
  (let
    (
      (opp (unwrap! (map-get? opportunities { opportunity-id: opportunity-id }) ERR-OPPORTUNITY-NOT-FOUND))
      (app (unwrap!
             (map-get? applications { opportunity-id: opportunity-id, talent: talent })
             ERR-NOT-REGISTERED))
    )
    (asserts! (is-curator-or-owner tx-sender)                          ERR-NOT-AUTHORIZED)
    (asserts! (get active opp)                                         ERR-OPPORTUNITY-INACTIVE)
    (asserts! (not (get finalized opp))                                ERR-VOTING-CLOSED)
    ;; Voting must have closed
    (asserts! (>= stacks-block-height (get vote-close-height opp))     ERR-VOTING-OPEN)
    (asserts! (not (get selected app))                                 ERR-ALREADY-SELECTED)
    (asserts!
      (< (get current-selections opp) (get max-selections opp))
      ERR-OPPORTUNITY-FULL
    )
    (map-set applications
      { opportunity-id: opportunity-id, talent: talent }
      (merge app { selected: true })
    )
    (map-set selections
      { opportunity-id: opportunity-id, talent: talent }
      {
        selected-at:  stacks-block-height,
        completed:    false,
        completed-at: u0
      }
    )
    (map-set opportunities { opportunity-id: opportunity-id }
      (merge opp { current-selections: (+ (get current-selections opp) u1) })
    )
    (match (map-get? talents { talent: talent })
      profile
        (map-set talents { talent: talent }
          (merge profile
            {
              opportunities-won: (+ (get opportunities-won profile) u1),
              reputation:        (+ (get reputation profile) REP-SELECTED),
              tier:              (get-tier (+ (get reputation profile) REP-SELECTED))
            }
          )
        )
      false
    )
    (ok true)
  )
)

;; Lock the opportunity: no further selections permitted
(define-public (finalize-opportunity (opportunity-id uint))
  (let
    (
      (opp (unwrap! (map-get? opportunities { opportunity-id: opportunity-id }) ERR-OPPORTUNITY-NOT-FOUND))
    )
    (asserts! (is-curator-or-owner tx-sender)                        ERR-NOT-AUTHORIZED)
    (asserts! (get active opp)                                       ERR-OPPORTUNITY-INACTIVE)
    (asserts! (not (get finalized opp))                              ERR-VOTING-CLOSED)
    (asserts! (>= stacks-block-height (get vote-close-height opp))   ERR-VOTING-OPEN)
    (map-set opportunities { opportunity-id: opportunity-id }
      (merge opp { finalized: true })
    )
    (ok true)
  )
)

;; Record that a selected talent has delivered the performance
(define-public (mark-completed
    (opportunity-id uint)
    (talent         principal))
  (let
    (
      (sel (unwrap!
             (map-get? selections { opportunity-id: opportunity-id, talent: talent })
             ERR-NOT-SELECTED))
    )
    (asserts! (is-curator-or-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get completed sel))       ERR-ALREADY-SELECTED)
    (map-set selections
      { opportunity-id: opportunity-id, talent: talent }
      (merge sel { completed: true, completed-at: stacks-block-height })
    )
    (match (map-get? talents { talent: talent })
      profile
        (map-set talents { talent: talent }
          (merge profile
            {
              opportunities-completed: (+ (get opportunities-completed profile) u1),
              reputation:              (+ (get reputation profile) REP-COMPLETED),
              tier:                    (get-tier (+ (get reputation profile) REP-COMPLETED))
            }
          )
        )
      false
    )
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-talent (talent principal))
  (map-get? talents { talent: talent })
)

(define-read-only (get-portfolio (portfolio-id uint))
  (map-get? portfolios { portfolio-id: portfolio-id })
)

(define-read-only (get-talent-portfolio-id (talent principal) (index uint))
  (map-get? talent-portfolio-index { talent: talent, index: index })
)

(define-read-only (get-opportunity (opportunity-id uint))
  (map-get? opportunities { opportunity-id: opportunity-id })
)

(define-read-only (get-application (opportunity-id uint) (talent principal))
  (map-get? applications { opportunity-id: opportunity-id, talent: talent })
)

(define-read-only (get-vote
    (opportunity-id uint)
    (voter          principal)
    (talent         principal))
  (map-get? votes { opportunity-id: opportunity-id, voter: voter, talent: talent })
)

(define-read-only (get-selection (opportunity-id uint) (talent principal))
  (map-get? selections { opportunity-id: opportunity-id, talent: talent })
)

(define-read-only (get-applicant-at (opportunity-id uint) (index uint))
  (map-get? opportunity-applicants { opportunity-id: opportunity-id, index: index })
)

(define-read-only (get-applicant-count (opportunity-id uint))
  (default-to { count: u0 }
    (map-get? opportunity-applicant-count { opportunity-id: opportunity-id }))
)

(define-read-only (get-talent-tier (talent principal))
  (match (map-get? talents { talent: talent })
    profile (ok (get tier profile))
    ERR-NOT-REGISTERED
  )
)

(define-read-only (get-talent-reputation (talent principal))
  (match (map-get? talents { talent: talent })
    profile (ok (get reputation profile))
    ERR-NOT-REGISTERED
  )
)

(define-read-only (get-voter-weight (voter principal))
  (match (map-get? talents { talent: voter })
    profile (ok (get-weight (get reputation profile)))
    ERR-NOT-REGISTERED
  )
)

(define-read-only (is-voting-open (opportunity-id uint))
  (match (map-get? opportunities { opportunity-id: opportunity-id })
    opp
      (ok (and
        (get active opp)
        (>= stacks-block-height (get vote-open-height opp))
        (<  stacks-block-height (get vote-close-height opp))
      ))
    ERR-OPPORTUNITY-NOT-FOUND
  )
)

(define-read-only (get-platform-stats)
  {
    total-talents:       (var-get total-talent-count),
    total-opportunities: (var-get total-opportunities),
    next-opportunity-id: (var-get next-opportunity-id),
    next-portfolio-id:   (var-get next-portfolio-id)
  }
)

;; Returns tier and weight for any reputation value - useful for off-chain UIs
(define-read-only (get-tier-info (rep uint))
  {
    tier:   (get-tier rep),
    weight: (get-weight rep)
  }
)

;; Check whether a voter has already voted for a specific talent in an opportunity
(define-read-only (has-voted
    (opportunity-id uint)
    (voter          principal)
    (talent         principal))
  (is-some (map-get? voter-opportunity-votes
    { opportunity-id: opportunity-id, voter: voter, talent: talent }))
)
