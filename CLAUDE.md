# Nexmile Rider app

Flutter app (Android and iOS) for Nexmile delivery partners. Nexmile is a food delivery service in India. Package `com.nexmile.rider`.

The customer app is a separate repo at `../Nexmile_FrontEnd` and follows the same structure. The splash, language and sign-in screens were carried over from it. A separate backend developer owns the Laravel API at `https://api.nexmile.in/api`. They send briefs that usually touch both apps, and replies to them are a regular deliverable.

`README.md` explains how a rider differs from a customer, the onboarding wizard, live dispatch, uploads and permissions. `docs/PUSH-SETUP.md` covers push. Trust the code over either where they differ.

## Working rules

- **Commit straight to `main`.** Both repos keep only `main`, with no feature branches. Commit or push only when the user asks.
- **Builds:** finish a change with `flutter analyze` and `flutter test`. Build an APK or an iOS app only when the user asks for one.
- **Never commit these:**
  - `android/key.properties`;
  - the keystores in `~/keystores/`;
  - `android/maps.properties` and `ios/Flutter/Secrets.xcconfig` (the Maps keys).

  Never print an API key.
- **Firebase files still tracked.** `google-services.json` and `GoogleService-Info.plist` are gitignored here, but they were committed before the ignore rule and git still tracks them. The fix is `git rm --cached android/app/google-services.json ios/Runner/GoogleService-Info.plist`. The user runs it; Claude was denied running it, so don't work around that. Don't rewrite history to remove the old copies; the backend developer asked for this.
- **Don't run `dart format` on existing files.** It reflows the hand-kept style and buries the real change. It's fine on brand-new files.

## Commands

```bash
flutter pub get
flutter analyze
flutter test               # about 220 tests

# Release APK. Needs this JDK. Never build this app and the customer app at the same time (Gradle conflicts).
JAVA_HOME=/Users/josephvijay/development/jdk/jdk-17.0.20.1+1/Contents/Home flutter build apk --release
# Kotlin-only check, no APK (run from android/):
JAVA_HOME=... ./gradlew :app:compileDebugKotlin

# iOS compile check, no signing. CocoaPods lives in ~/.gem, off the PATH.
export PATH="$HOME/.gem/ruby/2.6.0/bin:$PATH" LANG=en_US.UTF-8
flutter build ios --simulator --debug
```

To point the app at another server, use `--dart-define=NEXMILE_API_BASE_URL=http://10.0.2.2:8000/api`.

## Architecture

- **State:** Provider plus `ChangeNotifier` controllers in `features/rider/state`:
  - `RiderController` (profile, KYC, duty);
  - `OrderController` (board, active order, history, route preview);
  - `OfferController` (incoming offers);
  - `NavigationController`;
  - `PayoutController`.
- **Dependency injection:** `lib/app.dart` (`NexmileRiderApp`) takes every controller and service through its constructor, including `PushService`, `PermissionGateway` and `Compass`. Tests pass fakes. A new service follows the same pattern: a constructor parameter, a `Provider`, and a fake in the tests.
- **Design system:** `lib/core/design/design.dart` is the one import for screens. It provides:
  - `NxTokens`, read through `context.nx` (`ink`, `primary` and so on);
  - `NxColors`, including `routeBlue` and `routeBlueEdge` for maps;
  - `NxShadows`, spacing and radius;
  - the `Nx*` widgets (buttons, data rows, feedback, surfaces, tab bar), plus `NxHeroPattern` and `NxEmptyState`.

  New and redesigned screens use it. The older `core/theme` is still imported by the screens carried over from the customer app (sign-in, language) and by some order and navigation files.
- **Font:** Plus Jakarta Sans.

## Signing in

- OTP sign-in, mobile number first (code by SMS through MSG91 on the server), with "Use email instead". The request carries `intended_role: rider`.
- Email and phone are separate accounts on the server.
- The OTP screen says "expired, request a new one" after 5 wrong tries or `expires_in`, and says to use the newest message after a resend.
- The phone rules (`^[6-9]\d{9}$`, limits) are in the customer app's `docs/API.md`.

## Deleting the account

`features/profile/account_closure_sheet.dart`, opened from the profile's quiet "Delete account" button:
- `GET /v1/profile/closure` is asked first. Blockers (`ORDER_IN_HAND`, `PAYOUT_OWED`) are shown in the server's words, because they carry amounts only the server knows. A wallet balance that will be lost must be ticked as accepted.
- Then `DELETE /v1/profile`. The server takes the rider off duty and revokes every session in the same step, and the app then does what signing out does.
- A refusal keeps the account and shows the server's reason.
- Verified documents and settlement statements are kept by law; the server lists them in `retained`.

## Who may work

`RiderController` decides which screen a rider sees:
- `can_go_online` means "may this rider work at all", and it gates the home screen.
- `can_accept_orders` additionally needs the rider to be on duty. Only the board and the Accept button read it.
- A rider who is on duty keeps the home screen even after losing eligibility, so they can still go offline.

Everyone else lands on one of these screens according to KYC status: blocked, under review, rejected, or the onboarding wizard (`rider_gate_screen.dart`, `kyc_decision_screen.dart`).

## Features and where they live

- **Onboarding and KYC** (`presentation/onboarding`):
  - the wizard steps are identity, identity numbers, licence, vehicle, documents and bank, then a review step that submits;
  - uploads go to `/v1/rider/kyc/documents`: 5 MB at most, a photo or a PDF.
- **Permissions and phone setup** (`features/permissions`, `presentation/setup/phone_setup.dart`):
  - `RiderPermission` is location, notifications, battery, fullScreen and overlay;
  - the last three are Android only. Off Android, and in tests, `DeviceSetup` reports them as already allowed.
- **Order offers, the accept card** (`offers/incoming_offer_card.dart`, `state/offer_controller.dart`, `data/offer_models.dart`). The server dispatches in one of two modes:
  - `DISPATCH_MODE=push` sends a data-only `ORDER_OFFER` push, answered through `/v1/rider/offers/{id}/accept|reject`;
  - board mode sends `order.offer` pushes. The app shows those as a card too (`OrderOffer.fromBoardOrder`, with a 30-second window). Accepting goes through `/v1/rider/orders/{id}/accept`, and rejecting only dismisses the card.

  How the card reaches the rider:
  - the background push handler forwards dispatch messages to the running app through the `IsolateNameServer` port `nexmile.push.app`;
  - `offer_ringer.dart` loops the ring on the alarm stream (`audioplayers`);
  - on Android it brings the app to the front over other apps, which needs "Display over other apps";
  - **iOS cannot do that.** On iPhone the card shows while the app is open; from another app only the notification shows, and tapping it opens the card.
  - Notification channels: `nexmile_orders` and `nexmile_offers`.
- **Board, active delivery and history** (`presentation/orders`):
  - the active delivery screen has a map preview of the route (`OrderController.previewRoute`) that reloads after pickup;
  - history is sorted newest first (`RiderOrder.newestFirst`).
- **Navigation** (`presentation/navigation`):
  - styled like Google Maps: a blue route, a blue chevron, and the default Google map, switching to a dark map style (`kNavMapStyleDark`) when the app is in dark mode;
  - the route comes from `GET /v1/rider/orders/{id}/route` (polyline and steps), which the backend builds with the Routes API, two-wheeler mode;
  - the arrow follows the GPS direction at `ridingSpeed` (2.0 m/s) and above, and the compass below that;
  - a figure-8 calibration card appears when the compass is unsure.
- **Compass** (`core/services/compass.dart`):
  - Android: `CompassStream.kt` uses the fused rotation vector, switches axes when the phone stands upright, and corrects for magnetic declination;
  - iOS: the `CompassStream` in `AppDelegate.swift` uses Core Location headings;
  - both feed the `nexmile/compass` event channel. Availability comes from `hasCompass` on `nexmile/device`.
- **Payouts** (`presentation/payouts`): `/v1/rider/payouts`.
- **Chat with the customer** (`presentation/chat/order_chat_screen.dart`, `state/order_chat_controller.dart`, `data/order_chat_repository.dart`):
  - large quick replies first, with a "Stop before you type" note, then a text box;
  - the "Chat with {name}" button on the delivery screen shows only when the order's `chat.enabled` is true, with an unread badge;
  - `/v1/rider/orders/{id}/chat/messages`, polled every 4 s only while open;
  - a quick reply sends a code with its text, and `chatQuickReplyText` shows customer codes in the rider's language;
  - an `order.chat` push refreshes the active order, and a tap opens the chat over home (`PushDestination.chatOrderId`);
  - the customer app's `docs/API.md` has the contract.
- **Tips from customers:**
  - fields: `tip_amount` on the rider's own orders, and `tip_earnings` on a payout;
  - `RiderOrder.earnings` is the delivery fee plus the tip;
  - shown on the delivery screen (`_TipStrip`), the "Delivered" moment, order details, history rows and the payout receipt ("Tips");
  - never on the board or an offer: `OrderCard` and `OrderOffer.fromBoardOrder` use `deliveryFee` alone, so a tip can't decide which orders get taken;
  - an `order.tip` push refreshes the active order and history while the app is open.
- **Location:** while an order is in hand, location runs in geolocator's foreground service and is sent to `/v1/rider/location`. Only the "while in use" grant is needed.
- **Server load:**
  - the board polls `GET /v1/rider/orders/available` every 12 seconds;
  - location is posted every 25 seconds on duty and every 10 seconds on a delivery (`OrderController`).

  Keep these in mind before shortening any interval.
- **Crash reporting** (`core/services/crash_reporting.dart`):
  - Firebase Crashlytics, started in `main.dart` right after push starts Firebase;
  - release builds only, with no personal data attached;
  - the Gradle plugin is applied only when `google-services.json` is present, like google-services itself;
  - upgrade the `firebase_*` plugins together, never one alone. Each pins one exact Firebase iOS SDK, so mixing releases breaks the iOS build. `flutter pub upgrade firebase_core firebase_messaging firebase_crashlytics` keeps them in step;
  - iOS native crashes need a dSYM upload build phase in Xcode, which isn't added yet (Dart errors are reported without it).

## Native code

- **Android, `MainActivity.kt`.** The `nexmile/device` channel handles:
  - showing over the lock screen and waking the screen;
  - the full-screen alert and battery settings;
  - drawing over other apps and `bringToFront`;
  - `hasCompass` and `compassLocation`.

  `nexmile/compass` streams the compass. `AndroidManifest.xml` declares `SYSTEM_ALERT_WINDOW`.
- **iOS, `AppDelegate.swift`.** It provides the Maps key and both channels, but on `nexmile/device` it answers only `hasCompass` and `compassLocation`. The Dart side calls the Android-only methods only on Android.

## Languages and text

- **Languages:** 23 (English plus 22) in `lib/l10n/app_<code>.arb`. Untranslated keys fall back to English, so a new key needs only the English text, though translations are welcome.
- **ARB edits:** insert lines as text. Rewriting the files with `json.dumps` reformats every line.
- **Indic text:** never use negative `letterSpacing`, which collides conjuncts (digit-only money amounts are the only exception).

## Tests

- **Main file:** `test/widget_test.dart`. Its `_pumpApp` takes fakes, including `_FakeCompass` and `_FakePush`.
- **Other files:** `compass_test.dart`, `navigation_test.dart`, `offer_test.dart` and `push_destination_test.dart` cover the logic.
- **Pumping:** use `_pumpFrames` / `_pumpLive`, never `pumpAndSettle`. The app has animations that never end.
- **Map markers:** `ui.Image` encoding never finishes under fake async, so map markers fall back to a default pin. `runAsync` breaks the GoogleMap platform view.
- **Golden screenshots:** temporary screenshot tests go between `// >>> TEMP SHOTS` markers and are always removed afterwards.

## Open items (as of 2026-12-04)


- **Backend:** switch `DISPATCH_MODE` to `push`, first tested on one restaurant outside peak hours with a second rider phone.
- **User:**
  - create the server-side Routes API key;
  - rotate the old Maps key. If it is an app key, put the new key in both apps and rebuild before deleting the old one, or maps go blank on installed phones;
  - run the `git rm --cached` above.
- **On a device:**
  - check the iPhone compass arrow with the phone upright on a mount;
  - check the 30-second offer timeout after the backend's poll fix.
