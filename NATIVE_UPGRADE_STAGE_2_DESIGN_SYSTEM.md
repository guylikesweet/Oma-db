# OmaSales Native Upgrade — Stage 2 Brand and Design System

**Date:** 2026-12-13  
**Branch:** `native-android-migration`  
**Reference brand assets:** `mobile/assets/images/logo.png`, `mobile/assets/images/app_icon.png`, `mobile/assets/images/app_icon_foreground.png`

## Stage 2 objective

Establish one consistent Oma visual foundation for the native Android app without changing business workflows, API contracts, production Flutter code, or the separate native application identity.

## Implemented

### 1. Supplied company wordmark

- Added the exact `mobile/assets/images/logo.png` source asset to the native Android assets as `native-android/androidApp/src/main/assets/oma_logo_base64.txt`.
- Verified the stored base64 payload is byte-for-byte identical to the Flutter PNG source after whitespace normalization.
- Added `OmaBrandLogo` in `OmaBrand.kt`. It decodes the original transparent PNG off the UI thread and reuses the bitmap for the composition.
- Replaced the text-built OMA/SALES placeholder with the actual long OmaBuy logo on the splash screen, sign-in screen and authenticated app header.
- The logo has an accessible content description and a text fallback while the image loads. The native Compose navigation test waits for and asserts the real image semantics.

### 2. Launcher identity

- Replaced the generic ring-and-dot foreground vector with an Oma orange shopping-cart mark and green wheels/rail.
- Changed the adaptive icon background to the light Oma canvas so the orange and green mark remain distinct.
- Kept the application label `OmaSales`, application ID `com.omagroup.salesapp.native`, and Android 14+ minimum SDK unchanged.

### 3. Central design tokens and theme

Centralized the palette in `NativeBrandPalette` within `OmaBrand.kt`:

| Token | Value | Intended use |
|---|---|---|
| Primary green | `#006B43` | Primary actions and selected navigation |
| Deep green | `#064D35` | Hero surfaces and strong brand panels |
| Bright orange | `#FF5A1F` | Brand accents, not small text |
| Accessible orange text | `#B93800` | Orange text on light surfaces |
| Dark-theme orange text | `#FFFF8A55` | Orange text on dark surfaces |
| Main ink | `#18251F` | Primary light-theme text |
| Light canvas | `#FFF7F9F7` | App background |
| Light surface variant | `#FFEDF2EE` | Navigation icon wells and secondary surfaces |
| Outline | `#FFD9E3DC` | Quiet card boundaries |

- Centralized light and dark Material 3 color schemes in `OmaTheme`.
- Added shared typography hierarchy and shape tokens for cards, navigation icon wells and fields.
- Updated metric cards to use the shared card shape, outline and spacing.
- Added optional illustrative icon badges to dashboard metrics without changing the underlying values or API data.

### 4. Navigation iconography

Replaced the text-glyph navigation symbols with distinct rounded Material icons:

- Overview — Home
- Sales — Shopping cart
- Products — Inventory
- Operations — Local shipping
- Reports — Assessment
- Settings — Settings

Selected and unselected states have separate icon-well backgrounds and theme-aware foreground colours. Existing navigation labels, test tags, destinations, six-item navigation structure and wide-screen NavigationRail behaviour are preserved. Major navigation restructuring is intentionally left to the dedicated information-architecture stage.

### 5. Accessibility checks

The updated `NativeAccessibilityPolicyTest` asserts WCAG AA normal-text contrast for:

- Primary green against white and the light canvas
- Orange text against white
- Muted text against white and the light canvas
- Dashboard hero label against deep green
- Dark-theme orange against the dark background

The Compose navigation test also asserts that the supplied logo is actually rendered with its accessible content description, and retains the existing visible-label, click-action and 48dp navigation-target checks.

## Scope protections

- No changes to the Flutter production app on `main`.
- No changes to Flask, PostgreSQL, API payloads, sales, payments, shipping, delivery or notification business rules.
- No change to the native package ID or minimum Android version.
- No APK was built or distributed as part of this stage.
- No real-device acceptance was performed; it remains deferred until the final milestone as requested.

## Stage 2 exit criteria

- [x] Exact supplied long company logo integrated in native app surfaces.
- [x] Branded launcher mark and adaptive background updated.
- [x] Central light/dark palette, typography and shape tokens created.
- [x] Text-glyph navigation replaced with distinct illustrated icons.
- [x] Dashboard metric cards use the shared design treatment and contextual icons.
- [x] Automated contrast assertions updated.
- [x] Compose assertion added for the real company logo.
- [x] Final Android validation passed on code commit `2c5456b652d255d80b72edcb24c824f8a28462cd` (run `49097919878`): shared/Android unit tests passed, and Compose plus API instrumentation test sources compiled successfully.

**Stage 2 result: COMPLETE.** The native Android validation workflow passed. No APK was packaged and no emulator/device was launched.
