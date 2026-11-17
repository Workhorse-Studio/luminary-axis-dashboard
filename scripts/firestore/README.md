# Firestore Invoice Schema Migration Scripts

These scripts migrate existing invoice-related Firestore documents to match the current student/teacher invoice schemas used in `lib/schemas/student_invoice_data.dart` and `lib/schemas/teacher_invoice_data.dart`.

## Prerequisites

1. Node.js 18+
2. Install dependency once:

```bash
npm install firebase-admin
```

3. Authenticate with Application Default Credentials:

```bash
gcloud auth application-default login
```

Do not download a service-account key for these local maintenance scripts.

If your authorized identity is logged in through the Firebase CLI rather than
gcloud, set `FIREBASE_TOOLS_MODULE_DIR` to the installed `firebase-tools`
package directory. The scripts then reuse that login without writing a key.

Optional explicit project override:

```bash
--project=<your-gcp-project-id>
```

## Scripts

### 1) Invoice document migration

Dry-run:

```bash
node scripts/firestore/migrate_invoice_documents.cjs
```

Apply:

```bash
node scripts/firestore/migrate_invoice_documents.cjs --apply
```

What it does:
- Normalizes `global/archives/invoices/*` docs by `invoiceType`
- Enforces required fields for student and teacher invoice documents
- Removes irrelevant cross-type fields
- Sets `schemaVersion: 2` and `migratedAt`

### 2) User invoice reference normalization

Dry-run:

```bash
node scripts/firestore/migrate_user_invoice_references.cjs
```

Apply:

```bash
node scripts/firestore/migrate_user_invoice_references.cjs --apply
```

What it does:
- For students: normalizes `users/{id}.invoiceIds` to `List<String|null>`
- For teachers/admins: normalizes `users/{id}.invoiceIds` to `Map<String, String>`

### 3) Teacher invoice schema v3 migration

Dry-run:

```bash
bash scripts/firestore/migrate_teacher_invoice_schema_v3.sh
```

Apply:

```bash
bash scripts/firestore/migrate_teacher_invoice_schema_v3.sh --apply
```

What it does:
- Upgrades `global/archives/invoices/*` teacher docs from the old `adminName`/`terms`/`paidDateFormatted` shape to the current `agencyName`/`addressLine1`/`addressLine2`/`phoneNum`/`email`/`dueDateFormatted` shape
- Uses standard Axis contact defaults for the new teacher invoice issuer fields
- Derives `dueDateFormatted` as `invoiceDateFormatted + 14 days` when it is missing
- Removes the old teacher-only fields and sets `schemaVersion: 3` plus `migratedAt`
- Uses the Firestore REST API directly with `bash` and `curl`

### 4) Teacher schema legacy-field prune

Dry-run:

```bash
node scripts/firestore/prune_teacher_schema_legacy_fields_v1.cjs
```

Apply:

```bash
node scripts/firestore/prune_teacher_schema_legacy_fields_v1.cjs --apply
```

What it does:
- For `users/*` teacher documents: keeps the current `TeacherData` Firestore shape and removes the legacy aliases `addressLine1`, `addressLine2`, `phoneNum`, and `classIds`
- For `global/archives/invoices/*` teacher documents: keeps the current `TeacherInvoiceData` Firestore shape and removes `teacherName`, `address`, `addressLine1`, `addressLine2`, `phoneNum`, `email`, `adminName`, `terms`, `paidDateFormatted`, `schemaVersion`, and `migratedAt`
- Normalizes the canonical agency fields before deleting the removed ones, so dry-run/apply is safe against partially migrated teacher records

### 5) Student onboarding timestamp backfill

Dry-run:

```bash
node scripts/firestore/backfill_student_onboarded_at.cjs
```

Apply:

```bash
node scripts/firestore/backfill_student_onboarded_at.cjs --apply
```

What it does:
- Leaves an existing `users/{studentId}.onboardedAt` unchanged
- Otherwise uses the student's earliest dated class attendance/session entry
- Falls back to the start of the earliest term containing a non-negative class allocation because allocation counts do not contain individual session dates
- Ignores an earlier contaminated allocation when a later allocated term is the first one that had not already ended before the student document was created; bulk-imported students with no later allocation retain their earliest allocation
- Reports students with neither source as unresolved instead of inventing a date

After applying the backfill, run the controlled maintenance repair below. It
changes only registration-fee entries and references:

```bash
node scripts/firestore/realign_student_registration_fees.cjs
node scripts/firestore/realign_student_registration_fees.cjs --apply
```

Run the timestamp backfill first. The realignment script preserves invoice status, remarks, dates, and archived fee-only documents; it updates linked invoice entries/amounts and unlinks obsolete empty invoices.

After the patched application has been deployed, **Refresh Invoices** performs
the same term-aware reconciliation as part of the normal invoice refresh.

### 6) Temporal allocation and billing rollout

This rollout introduces immutable, half-open date intervals in
`studentAllocations` and `classTeacherAssignments`, plus idempotent
`billingCharges`. The stream collections identify the single current interval;
historical intervals remain unchanged. Existing invoice documents are retained
and receive a `studentId` only when ownership can be established from an
existing reference or a unique normalized student name.

Create and verify a complete logical snapshot before applying anything:

```bash
node scripts/firestore/snapshot_firestore.cjs \
  --project=luminary-axis-dashboard \
  --output=/secure/path/pre_temporal_billing_v1.json
```

Review the migration without writes:

```bash
node scripts/firestore/migrate_temporal_billing_v1.cjs \
  --project=luminary-axis-dashboard \
  --report=/secure/path/temporal_billing_v1_dry_run.json
```

Apply only after the compatible application, rules, and indexes are deployed:

```bash
node scripts/firestore/migrate_temporal_billing_v1.cjs \
  --project=luminary-axis-dashboard \
  --snapshot-manifest=/secure/path/pre_temporal_billing_v1.json.manifest.json \
  --report=/secure/path/temporal_billing_v1_apply.json \
  --apply
```

The apply command verifies the snapshot checksum and project, writes stable
document IDs in resumable batches, validates interval/cardinality invariants,
and only then marks the migration complete. A completed migration cannot be
applied a second time. Migrated allocations without an exact matching invoice
entry are marked `reviewRequired`; they are never auto-invoiced. Only charges
created by a new allocation workflow use `unbilled` and can be claimed into a
draft invoice.

The rollout records Joshua Chong Rong Kai's SL Mathematics withdrawal at
23 August 2026 00:00 Asia/Singapore as a provisional value. Replace it through
the normal allocation history workflow when the confirmed effective date is
available.

Emergency restore (explicitly destructive) verifies the same manifest first:

```bash
node scripts/firestore/restore_firestore_snapshot.cjs \
  --project=luminary-axis-dashboard \
  --snapshot-manifest=/secure/path/pre_temporal_billing_v1.json.manifest.json \
  --delete-rollout-docs \
  --apply --confirm-project=luminary-axis-dashboard
```

## Recommended execution order

1. `migrate_invoice_documents.cjs` (dry-run)
2. `migrate_user_invoice_references.cjs` (dry-run)
3. `migrate_teacher_invoice_schema_v3.sh` (dry-run)
4. `prune_teacher_schema_legacy_fields_v1.cjs` (dry-run)
5. `backfill_student_onboarded_at.cjs` (dry-run)
6. `realign_student_registration_fees.cjs` (dry-run)
7. Deploy the temporal-compatible application, Firestore rules, and indexes
8. `snapshot_firestore.cjs`, followed by `migrate_temporal_billing_v1.cjs`
   (dry-run)
9. Re-run the needed scripts with `--apply`, preserving this order
