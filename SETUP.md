# Omni — setup for signing, push and TestFlight

Everything here is a one-time human step in Apple's portals or in this repository's settings. Nothing in this repo
needs a Mac: GitHub Actions builds on hosted macOS runners (`runs-on: xcode-27`, Xcode 27.2).

## 0. What is already done

- Identity: display name **Omni**, bundle IDs `co.omniaiagency.hq`, `co.omniaiagency.hq.notifications`,
  `co.omniaiagency.hq.share`, `co.omniaiagency.hq.talk`, App Group `group.co.omniaiagency.hq`, URL scheme `omni`.
- `DEVELOPMENT_TEAM` is **`7XUQ54FV2A`** (Jonathan Roh, individual membership) in `project.yml`; the TestFlight
  workflow also passes the `APPLE_TEAM_ID` secret.
- App Store Connect app: **Omni AI Agency**, Apple ID `6846168226`, SKU `omni-agent-ios`, bundle ID `co.omniaiagency.hq`.
- Client edition is the default (`OMNI_EDITION: client` in `project.yml` → `-DOMNI_CLIENT_EDITION`): no Terminal, no
  Restart Gateway / Update Hermes on Status & Maintenance. `OMNI_EDITION=full` builds the operator edition.
- `.github/workflows/build.yml`: simulator build + unit tests on every push. `.github/workflows/testflight.yml`: manual
  signed archive + TestFlight upload.

## 1. Apple Developer Program

Jon already has a paid membership. Note the **Team ID** (developer.apple.com › Account › Membership details).

(For reference: enrolling costs $99/year; enrolling as an organization — so the seller shows as AI Enterprise Solutions
LLC — needs a D-U-N-S number for the LLC, which can take days to weeks; an individual enrollment is faster but shows the
person's name as the seller. If the current membership is individual and the App Store seller should be the LLC, an
organization membership is needed before public release.)

## 2. Identifiers (developer.apple.com › Certificates, Identifiers & Profiles)

The TestFlight workflow registers the extension bundle IDs and enables the capabilities itself through the App Store
Connect API (`scripts/omni/asc.py prepare`), and `xcodebuild -allowProvisioningUpdates` with the API key creates the
certificates, profiles and App Group assignment. If that ever fails, these are what must exist:

1. **App Group** `group.co.omniaiagency.hq`.
2. **App IDs** (explicit):
   - `co.omniaiagency.hq` — capabilities: App Groups (the group above), Push Notifications, HealthKit, Associated
     Domains, Communication Notifications.
   - `co.omniaiagency.hq.share` — App Groups (the group above).
   - `co.omniaiagency.hq.notifications` — no extra capabilities.
   - `co.omniaiagency.hq.talk` — no extra capabilities.
3. **iCloud:** the app uses no iCloud container today. If one is added later, use `iCloud.co.omniaiagency.hq`.
4. **Associated Domains** (password AutoFill): the entitlements list `webcredentials:www.omniaiagency.co`. For AutoFill
   to work, serve `https://www.omniaiagency.co/.well-known/apple-app-site-association` with
   `{"webcredentials":{"apps":["<TEAMID>.co.omniaiagency.hq"]}}`. Without it the app still works.

## 3. App Store Connect app record

App Store Connect › Apps › + › New App: platform iOS, name **Omni** (or another available name), primary language,
bundle ID `co.omniaiagency.hq`, SKU e.g. `omni-hq`. Upload needs the record to exist. Once it exists, put its numeric
Apple ID in `HermesKit/WhatsNew/WhatsNewGate.swift` (`appStoreID`) and set `reviewAvailable = true` if you want the
in-app "Rate" prompt.

## 4. Support and privacy pages

Live: **https://www.omniaiagency.co/support** and **https://www.omniaiagency.co/privacy/omni-app** (website repo
`kaisuupgrades-ship-it/ramped`, `web/app/support`, `web/app/privacy/omni-app`; the main `/privacy` links to the app's).
The app links to them (`App/Omni/OmniEdition.swift`, `OmniLinks`), and App Store Connect has them as the support URL
(version localization) and the privacy policy URL (app info). Keep the app policy in step with what the app sends.

## 5. TestFlight from GitHub Actions

1. App Store Connect › Users and Access › Integrations › **App Store Connect API** › Team Keys › generate a key with
   the **App Manager** role (Admin also works). Download `AuthKey_XXXXXXXXXX.p8` (only downloadable once).
2. Repository › Settings › Secrets and variables › Actions › New repository secret:
   - `APP_STORE_CONNECT_API_KEY_ID` — the key ID.
   - `APP_STORE_CONNECT_ISSUER_ID` — the issuer ID shown above the keys list.
   - `APP_STORE_CONNECT_API_KEY_P8` — the .p8 file base64-encoded: `base64 -i AuthKey_XXXXXXXXXX.p8 | pbcopy` (macOS) or
     `base64 -w0 AuthKey_XXXXXXXXXX.p8` (Linux).
   - `APPLE_TEAM_ID` — the 10-character Team ID.
   - `OMNI_DIST_KEY_PEM` — the RSA private key (PEM) of Omni's Apple Distribution certificate. **Already set**: generated
     once, stored only as this secret. The first run created the matching DISTRIBUTION certificate (expires
     2027-12-11). If you replace this secret, the next run creates a new certificate (teams allow ~3).
3. Actions › **TestFlight** › Run workflow. Inputs: `edition` (client), `identity` (`lite` = app only, the default;
   `full` = + notification/share/Live Activity extensions, App Group and push — needs the App Group set up, §2),
   `compile` (`incremental`; `wholemodule` takes 2+ hours on the runner), `build_number` (blank = run number + 100,
   must be higher than the last upload), `upload`.
   Signing is manual and API-driven (no devices or development profiles needed): `scripts/omni/asc.py prepare` registers
   bundle IDs/capabilities, `asc.py signing` reuses the certificate and recreates an App Store profile per bundle ID
   ("Omni AppStore <bundle id>"), xcodebuild archives with them and `-exportArchive` (`app-store-connect`,
   `destination=upload`) uploads. Then `asc.py wait` waits for processing and `asc.py testers` keeps the internal group
   **Omni Internal** (all builds) filled with the team's Account Holder/Admin users. Export compliance is answered by
   `ITSAppUsesNonExemptEncryption = NO` in Info.plist. Whole run: ~1 hour.
4. Testers install the **TestFlight** app on the iPhone, signed in with the Apple ID that got the invite email.
   For clients, add an external group in App Store Connect › TestFlight (needs a short Beta App Review) and share its
   public link. Nothing here submits to App Store review.

## 6. Push notifications

The upstream public push relay only delivers to the upstream app. Omni uses its own fork of the push add-on,
**kaisuupgrades-ship-it/hermes-hq-plugins** (`hermes-hq-push`): topic `co.omniaiagency.hq`, never the upstream relay,
and the APNs settings are read live from `~/.hermes/.env`, so adding them needs no restart. The app offers to install
it from there (`PushSetupOffer.pluginSource`).

1. developer.apple.com › Keys › + › **Apple Push Notifications service (APNs)** (Sandbox & Production) › download
   `AuthKey_YYYY.p8` once (note its Key ID). Keep it in `~/.hermes/secrets/appstore/` (600).
2. On each agent computer: `hermes plugins install kaisuupgrades-ship-it/hermes-hq-plugins/hermes-hq-push --enable`
   (the install scanner flags it as a community plugin: `--force` after review), restart the dashboard service the app
   reaches, copy the .p8 there (600) and add to `~/.hermes/.env`:
   `HERMES_HQ_APNS_KEY_PATH=/path/AuthKey_YYYY.p8`, `HERMES_HQ_APNS_KEY_ID=YYYY`, `HERMES_HQ_APNS_TEAM_ID=7XUQ54FV2A`.
   Reply alerts are sent by the dashboard process (`ReplyWatcher`), approval/question alerts by the gateway's hooks
   (loaded live by `hermes plugins install`). TestFlight and App Store builds register `production` tokens.
3. Push needs the shipping identity: TestFlight input `identity=push` (push + notification and Live Activity/widget
   extensions; no App Group, Share extension or Communication Notifications, which need the portal steps in §2) or
   `identity=full` (everything; needs the App Group `group.co.omniaiagency.hq` created and assigned to
   `co.omniaiagency.hq` and `co.omniaiagency.hq.share`, and Communication Notifications enabled on `co.omniaiagency.hq`,
   in the developer portal — the App Store Connect API can't do either).

Keep the .p8 files out of the repository.

## 7. Building on a Mac (optional)

```sh
brew install xcodegen
xcodegen generate                       # or HQ_ORIGINAL=YES xcodegen generate for the full shipping identity
open HermesHQNative.xcodeproj           # set your team (or edit DEVELOPMENT_TEAM in project.yml), pick a device, Run
```

## Not done / known limits

- The Mac (Catalyst) build still has upstream's Sparkle update feed and download links (`App/Mac/`): don't ship a Mac
  build without replacing them. The Windows app (`windows/`) is untouched and not built.
- The upstream "HQ add-on" plugins on the Hermes computer keep their names; the app calls them "Omni add-on" in places.
- Alternate app icons (Settings › Appearance › App Icon) all show the Omni mark for now.
