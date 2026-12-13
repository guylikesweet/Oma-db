# Native upgrade — Stage 3: operational navigation and workspaces

**Status: COMPLETE — implementation and automated validation passed.**  
**Branch:** `native-android-migration`  
**Stage 2 base:** `8e2cd6b7143b9bd949435e22ab6f29ced4c84637`

## Objectives delivered

- Promote Shipping and Deliveries from hidden Operations sub-sections to first-class navigation destinations.
- Keep the existing shipping and delivery workflows and API calls intact; this stage changes routing and information architecture, not business calculations.
- Keep the six compact navigation destinations within the mobile bottom bar: Overview, Sales, Products, Shipping, Deliveries, and More.
- Make the More workspace the home for Team Chat, Offline Sync, and Annie resource downloads, with direct access to Reports, Settings, and (for administrators) Staff.
- Route shipment/batch notifications directly to Shipping, delivery notifications directly to Deliveries, and chat notifications to More → Team Chat.
- Add a floating Team Chat shortcut over the authenticated workspace. Scrolling retracts it to a small edge-positioned chat control; tapping that control restores the full shortcut, and tapping either the restored shortcut or the full shortcut opens Team Chat in a dismissible floating conversation bubble.
- Preserve the app's native package identity and the Stage 2 Oma brand system.

## Existing capabilities deliberately preserved

Shipping continues to use the existing native `ShippingPage` and `OmaApi` calls for monthly sea/air rates, batch creation and locked manifests, batch detail, settlement confirmation, reminders, arrival notices, and arrival processing. Delivery continues to use `DeliveryPage` for ready-sale selection, same-batch/customer consolidation constraints, delivery creation, tracking/status history, required proof fields, and server-generated PDF labels.

No new client-side shipping or delivery pricing rules were introduced. The Flask API remains authoritative.

## Regression coverage added

- Navigation contract test now checks all six visible primary destinations and their 48dp minimum target.
- New route test opens Shipping and Deliveries independently and checks the More workspace plus its Reports/Settings/Staff access.
- New floating Team Chat test checks that the shortcut opens More → Team Chat.
- Existing authenticated dashboard, product, sales, and reports navigation regression remains in place.

## Validation evidence

- Native Android validation: [run 49104445304](https://github.com/guylikesweet/Oma-db/actions/runs/49104445304) — **success**. Shared and Android unit tests passed; Compose/API instrumentation test sources compiled.
- Full CI: [run 49104445308](https://github.com/guylikesweet/Oma-db/actions/runs/49104445308) — **success**. Backend, Flutter/mobile, and web-next jobs passed.
- Both successful runs validated code commit `df5a57a830b5a31c8bd4cd3aeb9606d5ee1212f8`.

## Validation boundaries

- Native Android validation is expected to run through the existing PR validation workflow.
- No release APK is built by this stage.
- No emulator or real-device test is run; the previously agreed final-device-acceptance deferral remains in force.
- Production `main`, the Flutter application, backend, and PR merge state are not changed by this stage.
