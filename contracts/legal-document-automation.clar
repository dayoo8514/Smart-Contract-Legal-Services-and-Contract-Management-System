;; Legal Document Automation Contract
;; Generates standardized contracts, wills, and legal agreements

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-TEMPLATE-NOT-FOUND (err u101))
(define-constant ERR-DOCUMENT-NOT-FOUND (err u102))
(define-constant ERR-INVALID-TEMPLATE (err u103))
(define-constant ERR-ALREADY-SIGNED (err u104))
(define-constant ERR-INVALID-SIGNATURE (err u105))

;; Data Variables
(define-data-var template-counter uint u0)
(define-data-var document-counter uint u0)

;; Data Maps
(define-map templates
  uint
  {
    name: (string-ascii 100),
    category: (string-ascii 50),
    creator: principal,
    template-content: (string-ascii 2000),
    required-fields: (list 20 (string-ascii 50)),
    created-at: uint,
    active: bool,
    usage-count: uint
  }
)

(define-map documents
  uint
  {
    template-id: uint,
    creator: principal,
    party-a: (string-ascii 100),
    party-b: (string-ascii 100),
    parameters: (list 20 {key: (string-ascii 50), value: (string-ascii 200)}),
    created-at: uint,
    status: (string-ascii 20),
    signatures: (list 10 {signer: principal, timestamp: uint, signature-hash: (buff 32)}),
    document-hash: (buff 32)
  }
)

(define-map user-templates
  principal
  (list 50 uint)
)

(define-map user-documents
  principal
  (list 100 uint)
)

(define-map template-categories
  (string-ascii 50)
  (list 100 uint)
)

;; Template Management Functions
(define-public (create-template
  (name (string-ascii 100))
  (category (string-ascii 50))
  (template-content (string-ascii 2000))
  (required-fields (list 20 (string-ascii 50)))
)
  (let
    (
      (template-id (+ (var-get template-counter) u1))
    )
    (asserts! (> (len name) u0) ERR-INVALID-TEMPLATE)
    (asserts! (> (len template-content) u0) ERR-INVALID-TEMPLATE)
    (asserts! (> (len required-fields) u0) ERR-INVALID-TEMPLATE)

    (map-set templates template-id
      {
        name: name,
        category: category,
        creator: tx-sender,
        template-content: template-content,
        required-fields: required-fields,
        created-at: block-height,
        active: true,
        usage-count: u0
      }
    )

    ;; Add to user templates
    (let
      (
        (current-templates (default-to (list) (map-get? user-templates tx-sender)))
      )
      (map-set user-templates tx-sender
        (unwrap-panic (as-max-len? (append current-templates template-id) u50)))
    )

    ;; Add to category index
    (let
      (
        (category-templates (default-to (list) (map-get? template-categories category)))
      )
      (map-set template-categories category
        (unwrap-panic (as-max-len? (append category-templates template-id) u100)))
    )

    (var-set template-counter template-id)
    (ok template-id)
  )
)

(define-read-only (get-template (template-id uint))
  (map-get? templates template-id)
)

;; Document Generation Functions
(define-public (create-document
  (template-id uint)
  (party-a (string-ascii 100))
  (party-b (string-ascii 100))
  (parameters (list 20 {key: (string-ascii 50), value: (string-ascii 200)}))
)
  (let
    (
      (document-id (+ (var-get document-counter) u1))
      (template (unwrap! (get-template template-id) ERR-TEMPLATE-NOT-FOUND))
      (document-hash (keccak256 (concat (unwrap-panic (to-consensus-buff? template-id))
                                       (unwrap-panic (to-consensus-buff? block-height)))))
    )
    (asserts! (get active template) ERR-INVALID-TEMPLATE)
    (asserts! (> (len party-a) u0) ERR-INVALID-TEMPLATE)
    (asserts! (> (len party-b) u0) ERR-INVALID-TEMPLATE)

    (map-set documents document-id
      {
        template-id: template-id,
        creator: tx-sender,
        party-a: party-a,
        party-b: party-b,
        parameters: parameters,
        created-at: block-height,
        status: "draft",
        signatures: (list),
        document-hash: document-hash
      }
    )

    ;; Update template usage count
    (map-set templates template-id
      (merge template {
        usage-count: (+ (get usage-count template) u1)
      })
    )

    ;; Add to user documents
    (let
      (
        (current-documents (default-to (list) (map-get? user-documents tx-sender)))
      )
      (map-set user-documents tx-sender
        (unwrap-panic (as-max-len? (append current-documents document-id) u100)))
    )

    (var-set document-counter document-id)
    (ok document-id)
  )
)

;; Digital Signature Functions
(define-public (sign-document (document-id uint))
  (let
    (
      (document (unwrap! (map-get? documents document-id) ERR-DOCUMENT-NOT-FOUND))
      (current-signatures (get signatures document))
      (signature-hash (keccak256 (unwrap-panic (to-consensus-buff? document-id))))
      (new-signature {signer: tx-sender, timestamp: block-height, signature-hash: signature-hash})
    )
    (asserts! (not (is-eq (get status document) "executed")) ERR-ALREADY-SIGNED)
    (asserts! (is-none (find-signature tx-sender current-signatures)) ERR-ALREADY-SIGNED)

    (let
      (
        (updated-signatures (unwrap-panic (as-max-len? (append current-signatures new-signature) u10)))
        (new-status (if (>= (len updated-signatures) u2) "executed" "partially-signed"))
      )
      (map-set documents document-id
        (merge document {
          signatures: updated-signatures,
          status: new-status
        })
      )
    )

    (ok true)
  )
)

(define-private (find-signature (signer principal) (signatures (list 10 {signer: principal, timestamp: uint, signature-hash: (buff 32)})))
  (fold check-signature signatures none)
)

(define-private (check-signature
  (signature {signer: principal, timestamp: uint, signature-hash: (buff 32)})
  (found (optional {signer: principal, timestamp: uint, signature-hash: (buff 32)}))
)
  (if (is-some found)
    found
    (if (is-eq (get signer signature) tx-sender)
      (some signature)
      none
    )
  )
)

;; Document Management Functions
(define-public (update-document-status (document-id uint) (new-status (string-ascii 20)))
  (let
    (
      (document (unwrap! (map-get? documents document-id) ERR-DOCUMENT-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get creator document)) ERR-NOT-AUTHORIZED)

    (map-set documents document-id
      (merge document { status: new-status })
    )

    (ok true)
  )
)

(define-public (deactivate-template (template-id uint))
  (let
    (
      (template (unwrap! (get-template template-id) ERR-TEMPLATE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get creator template)) ERR-NOT-AUTHORIZED)

    (map-set templates template-id
      (merge template { active: false })
    )

    (ok true)
  )
)

;; Query Functions
(define-read-only (get-document (document-id uint))
  (map-get? documents document-id)
)

(define-read-only (get-user-templates (user principal))
  (default-to (list) (map-get? user-templates user))
)

(define-read-only (get-user-documents (user principal))
  (default-to (list) (map-get? user-documents user))
)

(define-read-only (get-templates-by-category (category (string-ascii 50)))
  (default-to (list) (map-get? template-categories category))
)

(define-read-only (get-template-count)
  (var-get template-counter)
)

(define-read-only (get-document-count)
  (var-get document-counter)
)

;; Validation Functions
(define-private (validate-required-fields
  (required-fields (list 20 (string-ascii 50)))
  (provided-params (list 20 {key: (string-ascii 50), value: (string-ascii 200)}))
)
  (fold check-required-field required-fields true)
)

(define-private (check-required-field (field (string-ascii 50)) (valid bool))
  (if valid
    (is-some (find-parameter field (list)))
    false
  )
)

(define-private (find-parameter
  (field (string-ascii 50))
  (params (list 20 {key: (string-ascii 50), value: (string-ascii 200)}))
)
  (fold check-parameter params none)
)

(define-private (check-parameter
  (param {key: (string-ascii 50), value: (string-ascii 200)})
  (found (optional {key: (string-ascii 50), value: (string-ascii 200)}))
)
  (if (is-some found)
    found
    (if (is-eq (get key param) "")
      (some param)
      none
    )
  )
)

;; Document Versioning Functions
(define-public (create-document-version
  (original-document-id uint)
  (updated-parameters (list 20 {key: (string-ascii 50), value: (string-ascii 200)}))
)
  (let
    (
      (original-document (unwrap! (get-document original-document-id) ERR-DOCUMENT-NOT-FOUND))
      (new-document-id (+ (var-get document-counter) u1))
      (document-hash (keccak256 (concat (unwrap-panic (to-consensus-buff? original-document-id))
                                       (unwrap-panic (to-consensus-buff? block-height)))))
    )
    (asserts! (is-eq tx-sender (get creator original-document)) ERR-NOT-AUTHORIZED)

    (map-set documents new-document-id
      (merge original-document {
        parameters: updated-parameters,
        created-at: block-height,
        status: "draft",
        signatures: (list),
        document-hash: document-hash
      })
    )

    (var-set document-counter new-document-id)
    (ok new-document-id)
  )
)
