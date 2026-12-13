# Native upgrade — Stage 4: sale receipt workflow

**Status: COMPLETE — implementation and automated validation passed.**  
**Branch:** `native-android-migration`

## Scope

Bring the native sale-detail receipt experience to parity with the existing Flutter receipt workflow while retaining the Flask server as the authority for receipt eligibility and content.

## Delivered

- Sale details now expose separate Print receipt and Share receipt actions.
- Added a receipt dialog with PNG, JPG and PDF format selection and an on-screen image preview for PNG/JPG.
- The dialog fetches the existing authenticated server-generated receipt endpoints:
  - `GET /api/v1/sales/{id}/receipt.png`
  - `GET /api/v1/sales/{id}/receipt.jpg`
  - `GET /api/v1/sales/{id}/receipt.pdf`
- Sharing uses Android's native Sharesheet and a narrowly scoped FileProvider URI. Receipt files are staged in the app's private cache; no broad storage permission is requested.
- Printing uses the server-generated PDF bytes through Android PrintManager. The app opens the system print UI; actual printer availability and completion remain system/user controlled.
- Receipt downloads use a dedicated 90-second read timeout / 95-second total call timeout, leaving ordinary API requests on their existing shorter timeout.
- Loading progress is visible; a slow-server explanation appears after eight seconds; failed or ineligible requests display the server's error and offer retry.
- Payment eligibility remains server-enforced: a first verified payment must exist (unless the sale is already marked Paid); cancelled and refunded sales are refused. This preserves Pay Small Small receipts after a verified instalment. The client does not fabricate receipts or bypass these rules.

## Regression coverage

- API contract tests cover authenticated PDF, PNG and JPG endpoints, unsupported format rejection, and the server's unpaid-sale refusal message.
- Compose regression opens a sale's detail view, invokes Print receipt, waits for the server-generated PDF preview state, and verifies the PDF endpoint was called.
- Existing payment, sale, shipping, delivery, security and navigation tests remain in the validation suite.

## Validation evidence

- Native Android validation: [run 49112596236](https://github.com/guylikesweet/Oma-db/actions/runs/49112596236) — **success**. Shared module tests, Android unit tests, and Compose/API instrumentation test-source compilation passed. The receipt UI regression and receipt API contract tests are included in this run.
- Full CI: [run 49112596208](https://github.com/guylikesweet/Oma-db/actions/runs/49112596208) — **success**. Backend, mobile/Flutter, and web-next jobs passed.
- Both runs validated native code commit `6fb37a7b6daa1076ff743e4ccf07d0f81ebb86d5`.

## Safety boundaries

- No business or payment data is modified by receipt generation, sharing or printing.
- No new receipt rendering or payment eligibility logic is duplicated in the Android client.
- No release APK, emulator run or real-device test is part of this stage.
- Production `main`, Flutter code and backend receipt endpoints are not modified.
