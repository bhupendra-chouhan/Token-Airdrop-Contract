(define-fungible-token airdrop-token)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-already-claimed (err u101))
(define-constant err-invalid-proof (err u102))
(define-constant err-airdrop-not-active (err u103))
(define-constant err-invalid-amount (err u104))

;; Data variables
(define-data-var merkle-root (buff 32) 0x)
(define-data-var airdrop-active bool false)
(define-data-var total-airdrop-amount uint u0)
(define-data-var claimed-amount uint u0)

;; Maps to track claims
(define-map claimed-addresses
    principal
    bool
)

(define-map user-allocations
    principal
    uint
)


;; Initializes the airdrop with merkle root and total allocation
(define-public (setup-airdrop
        (root (buff 32))
        (total-amount uint)
    )
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> total-amount u0) err-invalid-amount)
        ;; Set merkle root and total amount
        (var-set merkle-root root)
        (var-set total-airdrop-amount total-amount)
        (var-set airdrop-active true)
        ;; Mint tokens for the airdrop
        (try! (ft-mint? airdrop-token total-amount (as-contract tx-sender)))
        (print {
            action: "airdrop-setup",
            merkle-root: root,
            total-amount: total-amount,
        })
        (ok true)
    )
)


;; Allows eligible users to claim their tokens using merkle proof
(define-public (claim-airdrop
        (amount uint)
        (merkle-proof (list 10 (buff 32)))
    )
    (let (
            (claimer tx-sender)
            (leaf-hash (sha256 (concat
                (unwrap-panic (to-consensus-buff? claimer))
                (unwrap-panic (to-consensus-buff? amount))
            )))
        )
        ;; Check if airdrop is active
        (asserts! (var-get airdrop-active) err-airdrop-not-active)
        ;; Check if user hasn't claimed already
        (asserts! (is-none (map-get? claimed-addresses claimer))
            err-already-claimed
        )
        ;; Verify merkle proof
        (asserts!
            (verify-merkle-proof leaf-hash (var-get merkle-root) merkle-proof)
            err-invalid-proof
        )
        ;; Mark as claimed
        (map-set claimed-addresses claimer true)
        (map-set user-allocations claimer amount)
        ;; Update claimed amount
        (var-set claimed-amount (+ (var-get claimed-amount) amount))
        ;; Transfer tokens to claimer
        (try! (as-contract (ft-transfer? airdrop-token amount tx-sender claimer)))
        (print {
            action: "airdrop-claimed",
            claimer: claimer,
            amount: amount,
        })
        (ok amount)
    )
)

;; Function 3: Verify Merkle Proof
;; Helper function to verify merkle proof validity
(define-read-only (verify-merkle-proof
        (leaf (buff 32))
        (root (buff 32))
        (proof (list 10 (buff 32)))
    )
    (let ((computed-hash (fold merkle-proof-fold proof leaf)))
        (is-eq computed-hash root)
    )
)

;; Helper function for merkle proof verification
(define-private (merkle-proof-fold
        (proof-element (buff 32))
        (current-hash (buff 32))
    )
    (let ((combined (if (< current-hash proof-element)
            (concat current-hash proof-element)
            (concat proof-element current-hash)
        )))
        (sha256 combined)
    )
)

;; Read-only functions for querying state
(define-read-only (get-airdrop-status)
    (ok {
        active: (var-get airdrop-active),
        merkle-root: (var-get merkle-root),
        total-amount: (var-get total-airdrop-amount),
        claimed-amount: (var-get claimed-amount),
        remaining-amount: (- (var-get total-airdrop-amount) (var-get claimed-amount)),
    })
)

(define-read-only (has-claimed (user principal))
    (ok (is-some (map-get? claimed-addresses user)))
)

(define-read-only (get-user-allocation (user principal))
    (ok (map-get? user-allocations user))
)

(define-read-only (get-balance (account principal))
    (ok (ft-get-balance airdrop-token account))
)

;; Owner function to close airdrop and withdraw unclaimed tokens
(define-public (close-airdrop)
    (let ((remaining-tokens (- (var-get total-airdrop-amount) (var-get claimed-amount))))
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (var-get airdrop-active) err-airdrop-not-active)
        (var-set airdrop-active false)
        ;; Transfer remaining tokens back to owner
        (if (> remaining-tokens u0)
            (try! (as-contract (ft-transfer? airdrop-token remaining-tokens tx-sender contract-owner)))
            true
        )
        (print {
            action: "airdrop-closed",
            remaining-tokens: remaining-tokens,
        })
        (ok remaining-tokens)
    )
)