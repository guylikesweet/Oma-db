# OmaSales Native UI Upgrade — Stage 1 Implementation Record

**Branch:** `native-android-migration`  
**Scope:** UI/UX transformation and architectural foundation  
**Flutter production branch:** unchanged  
**Release APK:** not built as part of this Stage 1 implementation

## Baseline audit

The existing parity audit in `NATIVE_UPGRADE_STAGE_1_AUDIT.md` remains the source inventory for comparing Flutter workflows with native destinations. The current native app already has a shared Oma palette, long company wordmark, responsive NavigationBar/NavigationRail, and separate source files for several major workspaces. This implementation builds on those assets instead of replacing the brand.

The audit identified the following UI consistency and architecture gaps:

- Authenticated header, dashboard, account profile, staff directory and chat rendered usernames independently.
- Role labels were plain text in some places and absent in others; no shared visual hierarchy existed.
- The floating Team Chat shortcut relied on implicit content sizing, leaving its text vulnerable to clipping on narrow layouts.
- Team messages were presented as full-width cards rather than distinct incoming/outgoing conversation bubbles.
- The top-level `Page` model and navigation icon rendering were embedded in the large Activity source file.
- The Activity still coordinates many page destinations; future stage work must continue extracting feature screens without mixing backend business rules into composables.

## Implemented in this Stage 1 pass

### Shared identity and role components

Added `UserIdentity.kt` as the single display standard:

- `displayUsername` capitalizes only the first character for display. It does not modify login credentials, stored usernames, or API identifiers.
- `isAdminIdentity` recognizes the explicit admin role and the admin/primary-admin flags.
- `UserRoleBadge` gives ADMIN a stronger Oma-green treatment and STAFF a quieter neutral treatment.
- `UserIdentityLabel` combines a safely truncated display name, the role badge and optional supporting text.

Applied the shared component to the authenticated app header, dashboard identity area, account profile card and staff directory. Team-chat sender and quoted names now use the same display-name formatter; sender badges are shown only when role metadata or the authenticated sender's role is known.

### Chat visual improvements

- Incoming and outgoing messages now align to opposite sides.
- Message surfaces use distinct rounded bubble shapes and theme-aware colours.
- Bot messages receive the warm secondary surface.
- The global Team Chat shortcut has a defined minimum width and height, explicit horizontal/vertical content padding, and a non-wrapping label.
- Existing open/retract/restore behaviour and dialog state are retained.

This is the Stage 1 visual foundation only. Chat operations, real-time delivery and backend functionality remain Stage 2 work.

### Navigation, page hierarchy and design-system separation

- Moved the top-level page model and navigation icon component into `NativeNavigation.kt`, separating destination identity/rendering from Activity orchestration.
- Added `OmaPageHeader.kt` as the shared title/description hierarchy and applied it to Overview, Sales, Products, Customers, Shipping, Deliveries, Reports, Settings, Staff, More tools, Offline & Sync, Annie resources and Team Chat.
- Extended the shared Oma design tokens with common screen, section, control and floating-action insets.
- Explicitly defined light/dark primary and secondary container colours so role badges and chat bubbles remain on-brand rather than inheriting Material defaults.

### Regression coverage added

- Display-name formatting covers lower-case, punctuation, Unicode, blank and already-capitalized values.
- Admin-role detection covers role strings and explicit admin flags.
- Compose navigation tests check that the authenticated header and dashboard display the same capitalized username and ADMIN badge.
- Settings/profile and staff-page tests check the shared identity presentation.
- The floating Team Chat test checks that the label is visible before opening the chat.

## Stage 1 acceptance boundary

Stage 1 is not declared complete solely because these source changes exist. The native validation workflow must compile the app, run shared/Android unit tests, and compile Compose/API instrumentation test sources. Any test failure must be inspected and fixed before Stage 1 is marked complete.

The following remain deliberately outside Stage 1:
- Enabling production writes or removing the existing read-only safety gate.
- Implementing chat delivery semantics, attachments/reactions reliability, Annie operations or private primary-admin access.
- Activating incomplete business workflows.
- Release APK creation, installation and real-device acceptance.

Those belong to Stage 2 or Stage 3 under the agreed plan.
