# OmaSales UI and interaction audit

Repository: `guylikesweet/Oma-db`  
Branch: `main`  
Platform target: Android 14+ (minimum API 34), Flutter Web retained  
Brand: Oma green and orange  
Non-negotiable: preserve existing APIs, business rules, permissions, offline queue, sync semantics, receipt generation, original launcher assets, and all working business actions.

## Audit scope and screen inventory

### App shell and identity
- [ ] Startup, initialization failure, session restoration and login
- [ ] Main navigation: Sales, Products, Home, Stock, More
- [ ] Wide-screen navigation rail and responsive workspace
- [ ] Global chat launcher, app bars, safe areas, system bars and keyboard behavior
- [ ] Loading, empty, offline, error, retry and success states

### Core trading workflow
- [ ] Dashboard metrics, shortcuts, activity, sync status and refresh
- [ ] Products list, search, filters, product create/edit, image handling and product detail
- [ ] Sales list, search/filter, create stock sale, create preorder, sale detail and status changes
- [ ] Sale receipts, payment history, Pay Small Small installments, verification and outstanding balances
- [ ] Stock summary, stock adjustment, quantity validation and low-stock states
- [ ] Customer/order journey, batch assignment and status progression

### Shipping and fulfilment
- [ ] Shipment batch list, create batch, batch detail/manage, reminders and arrival actions
- [ ] Shipping charge notices, arrival notifications and demurrage presentation
- [ ] Delivery list, create delivery, delivery detail, package dimensions/weight and labels
- [ ] Shipping rates, rate categories, editing and effective-date states

### Business intelligence and administration
- [ ] Reports landing, sales report, shipping report and inventory report
- [ ] Settings, business profile/branding, labels and protected actions
- [ ] User management, create/edit/delete user and role restrictions
- [ ] Audit log, clear test data and confirmation/biometric flows
- [ ] Change password, personal profile/photo and appearance preferences
- [ ] Sync queue, retry/discard flows and offline conflict visibility

### Team collaboration and assistant
- [ ] Team chat, message list, composer, mentions, reactions and edit/delete/copy
- [ ] Image attachments, audio recording/playback and 30-day media expiry messaging
- [ ] Annie activation, model download/progress/resume, prompts, errors and response states
- [ ] Push notification entry points and deep-link destinations

## Implemented source-level refinements (2026-12-30)

- The shared Material 3 theme now gives text and icon buttons a minimum 48 dp target, with padded tap-target behavior.
- The global team-chat launcher now collapses while the active workspace scrolls down, leaves a fully visible icon target peeking from the screen edge, and expands again on upward scrolling or activation.
- The app-wide theme, brand surfaces, identity badges, responsive workspace navigation, and screen-level feature heroes remain shared foundations. These are implementation notes, not a claim that every screen has passed visual or accessibility acceptance.

## Design quality gates

1. One consistent Material 3 design system: typography scale, spacing, radii, elevation, iconography, buttons, fields, chips and cards.
2. Clear page hierarchy: title/context, primary action, useful summary, content, secondary actions.
3. Responsive layouts for compact phones, large phones, tablets and desktop web.
4. Motion is purposeful and brief; respect reduced-motion accessibility settings.
5. Accessibility: contrast, scalable text, semantics, touch targets, focus order and keyboard navigation.
6. Data-rich screens use readable hierarchy, not decorative card overload.
7. All forms have clear validation, saving feedback, disabled states and recovery paths.
8. Preserve business permissions and data handling; never expose cost price to handlers.
9. Keep offline-first behavior truthful: distinguish saved locally, queued, syncing and synced.
10. Do not change backend contracts or business rules as part of a visual refactor unless a defect is proven and covered by tests.

## Verification required before release

- [ ] `flutter analyze`
- [ ] Existing Flutter tests plus focused widget tests for redesigned screens
- [ ] Android release APK build with minSdk 34 / target SDK 36
- [ ] Launch and navigation smoke test on Android 14+ device/emulator
- [ ] Verify existing sale, stock, batch, delivery, rates, receipt, Pay Small Small, chat and Annie workflows
- [ ] Verify web build and responsive layout
- [ ] Review screenshots of every primary screen at phone and wide widths

Status: audit inventory established. Individual screens are redesigned and marked complete only after code review and verification; this document does not claim the entire app is finished.
