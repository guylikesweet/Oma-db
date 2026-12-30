# OmaSales Phase 4–5: UI and production-readiness gates

This document records the implementation and release gates for the existing Flutter application and Next.js web workspace. The working Flutter client remains the mobile baseline. Changes are made on `main`; this document does not authorize production deployment, destructive data changes, or replacement of the Flutter client.

## Phase 4 — experience consistency

- Preserve the shared seven-area workspace and all existing business workflows.
- Keep Oma green as the primary action colour and orange as a restrained accent.
- Use Material 3, a consistent typography scale, rounded surface hierarchy, predictable form spacing, and touch targets suitable for phones.
- Keep loading feedback branded and descriptive instead of showing an unlabelled generic spinner during account-scope protection.
- Retain responsive web layouts and existing role-based navigation, financial visibility, and account-scoped offline data.

### UI acceptance checks

- [ ] Android phone: dashboard, sales, products, finance, fulfilment, tools, and more are usable without clipped controls.
- [ ] Tablet: navigation and forms use available width without stretching fields or creating horizontal overflow.
- [ ] Web desktop: keyboard navigation, focus visibility, responsive layout, and role-based navigation remain intact.
- [ ] Light and dark themes maintain readable contrast and brand roles.
- [ ] Loading, empty, error, offline, and success states are distinguishable.
- [ ] Sale, stock, payment, shipment, delivery, and profit screens preserve their existing business rules.

## Phase 5 — automated verification

Run the following on every candidate release:

1. Backend: compile, full pytest suite, migration graph single-head check, app factory and health checks, auth/permission tests, financial and inventory regression tests.
2. Flutter: dependency resolution, static analysis, full widget/unit tests, architecture tests, sync reliability tests, Android ARM64 debug build, Android package/SDK contract check, and web release build.
3. Next.js: strict TypeScript check, production static export, exported asset parity with Flask-served web assets, Playwright browser tests, and accessibility checks.
4. Data integrity: verify migrations against a disposable test database; reconcile sales, customer payments, inventory movements, stock cost layers, shipping, and profit allocations. Never run test migrations against production.
5. Release: confirm backup/restore procedure, secrets, Firebase configuration, API health, rollback package, monitoring, and staff support process before a production release.

### Offline session restoration and local recovery

The encrypted Android workspace now stores the last server-verified staff identity only after the account-scope guard succeeds. A cold start can restore that identity when the network is unavailable, provided the saved bearer token remains present. First-time sign-in remains online-only; a server-confirmed 401, explicit sign-out, or inactivity lock clears the cached identity. Missing-key recovery is available from startup only after a fresh server identity check and preserves the unreadable database as a recovery archive.

### Profit-allocation transfer stages

Profit allocation now has two distinct, audited transitions per bucket: **sent to accounts** and **dispensed**. Recording the transfer requires the exact calculated amount, destination account, and a globally unique transaction reference. A separate confirmation action records the confirming administrator and timestamp only after the funds have actually been distributed. Duplicate sends and duplicate confirmations are rejected. Existing one-step historical transfer records are migrated as already dispensed so their accounting history is preserved.

### Web export synchronization ordering

When a commit changes `web-next/`, the web CI job still runs TypeScript, the Next.js production build, and browser regression checks, but defers the committed-export parity check while the static-export synchronization workflow is building the matching Flask-served assets. The sync workflow commits the generated export without `[skip ci]`; that generated-only commit triggers CI again, where exact file parity is required. This avoids racing two independent workflows and prevents an out-of-date static export from being mistaken for the tested web build.

## Required manual acceptance (not simulated by CI)

These checks remain release blockers until evidence is recorded. Automated CI cannot substitute for physical hardware or a production-like database restore.

- Install the candidate APK on a Samsung S22 Ultra running Android 16 and verify upgrade/install, login, sale creation, receipt, inventory, shipping, delivery, chat, notifications, and printing.
- Test airplane mode, app force-close/reopen, connectivity loss during writes, retry, duplicate prevention, and staff account switching with queued work.
- Test camera/photo permissions, file sharing, printer integration, and notification behavior on a physical device.
- iOS/iPhone compatibility is outside the current OmaSales release scope; do not add an iOS release gate or claim iOS support. Revisit only if the product owner changes scope.
- Test supported desktop browsers and tablet breakpoints with real devices where available.
- Verify production PostgreSQL backup restoration and migration rehearsal using a sanitized copy.

## Release status vocabulary

- **Automated pass** means the corresponding CI job completed successfully.
- **Manual pass** requires recorded real-device or deployment evidence.
- **Blocked** means a required secret, service, device, credential, or permission was unavailable.
- **Not tested** must never be reported as passed.

A green CI run is necessary but does not by itself authorize production deployment. No production migration or deployment is performed by this phase without an explicit release instruction.
