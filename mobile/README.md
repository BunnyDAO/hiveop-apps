# HiveOp phone shell (Capacitor)

`npm run sync` builds the offline page and shell asset, then `cap sync`.

## Push notifications

- Android: `npm run fetch:firebase` writes `android/app/google-services.json` (gitignored; needs `firebase login`).
  Without it the build still succeeds and the app has no push (the site does not see the `push` capability).
- iOS: `ios/App/App/App.entitlements` carries `aps-environment`. The Push Notifications capability must be
  enabled on the `io.hiveop.app` id in the owner's Apple developer account before a device build is signed.
- Backend needs `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_KEY_P8` (+ `APNS_ENV`) and `FCM_SERVICE_ACCOUNT_JSON`.
- Try a tap on a simulator: `xcrun simctl push <device> io.hiveop.app payload.json` with
  `{"aps":{"alert":{"title":"t","body":"b"},"badge":2},"path":"/inbox"}`.

## Store purchases (iap-04, ADR-0003)

The `store-purchase` bridge capability uses the RevenueCat SDK natively. It is advertised only by builds that
carry a real **public** SDK key; with the placeholder the capability is off and the site falls back to link-out/hidden.
Public keys are not secrets, but never commit real ones.

- iOS: build setting `REVENUECAT_PUBLIC_KEY` (placeholder `appl_PLACEHOLDER` in the App target) flows to the
  Info.plist key `RevenueCatPublicKey`. Override per build: `xcodebuild ... REVENUECAT_PUBLIC_KEY=appl_xxx`.
- Android: `BuildConfig.REVENUECAT_ANDROID_KEY` (placeholder `goog_PLACEHOLDER`), from `-PREVENUECAT_ANDROID_KEY=goog_xxx`,
  env `REVENUECAT_ANDROID_KEY`, or `android/key.properties`.
- Products must be attached to a RevenueCat offering; `storeOfferings()` lists every package of every offering.
- Bridge: `storeOfferings()`, `storePurchase(productId)`, `storeRestore()` (outcome `purchased|cancelled|pending|failed`
  only, never entitlement), `storeManageSubscriptions()`, `storeSetUser(userId)`, `storeClearUser()`. Purchase and
  restore refuse (reject) until `storeSetUser` has succeeded.
- Verify without a store account: `npm test`, `xcodebuild -project ios/App/App.xcodeproj -scheme App -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`,
  and `cd android && ./gradlew testDebugUnitTest assembleDebug` (needs JDK 21 and `npm run sync` first).
