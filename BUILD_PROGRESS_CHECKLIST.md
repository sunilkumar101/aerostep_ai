# AeroStep AI — Build Progress Checklist

Source of truth: `CLAUDE.md` + `aerostep_master_build_publish_runbook.md`.

## Phase 1: Smart Open-Source Bootstrap & Stitch Asset Ingestion
- [x] Stitch assets located (already extracted under `ui_ux_stitch_assets/stitch_aerostep_ai_fitness_app/stitch_aerostep_ai_fitness_app/`; no zip present)
- [x] DESIGN.md + design tokens read; 15 screen folders + 2 runner photos inspected
- [x] Flutter project initialised (Android + iOS), applicationId / bundle id `com.sunilkhatri.aerostep`
- [x] Runner photos copied to `assets/images/hero_runner_light.png` / `hero_runner_dark.png`
- [x] Packages added: riverpod, go_router, shared_preferences, drift (+drift_flutter), pedometer, sensors_plus, flutter_activity_recognition, health, permission_handler, flutter_foreground_task, disable_battery_optimization, device_info_plus, google_fonts, fl_chart, home_widget, google_mobile_ads, share_plus, url_launcher
- [x] `flutter pub get` + `flutter analyze` clean
- Note: `sqlite3_flutter_libs` is end-of-life upstream; replaced with `drift_flutter` (bundles sqlite via build hooks).
- **[VERIFIED PASS] 2026-11-17T09:51Z**

## Phase 2: Warm Bento Dynamic UI/UX (13 screens + light/espresso themes)
- [x] Design system (`lib/design_system/`): tokens, light + espresso themes, Bento/Tangerine/Charcoal/Cyan cards, segmented pills, ring, dock
- [x] Contrast fix: `CharcoalCard` forces white text; `AeroSegmented` active pill = #141416 + #FFFFFF (Trends "Week" + "Century Streak")
- [x] Unified `AeroFloatingBottomDock` (Home / Analysis / Trails / Squads + AI Sparkle FAB with pulsing cyan dot)
- [x] All Stitch screens implemented and wired (onboarding L/D, smart setup, home, tracker L/D, analysis, trends, live walk, trails, squads, AI coach hub + stride coach, widgets/watch, unlock pass)
- [x] Zero RenderFlex overflow at 360x640 — `test/app_smoke_test.dart` (13 cases, light + dark, every tab/sub-view/route, scrolled)
- **[VERIFIED PASS] 2026-11-17T11:10Z**

## Phase 3: Pedometer engine, anti-shake, OEM battery, UTC ledger
- [x] Hardware step counter engine (`lib/core/pedometer/step_engine.dart`); accelerometer (~120 Hz) only while validating a new bout
- [x] Anti-shake / vehicle gate: 60–220 SPM sustained > 6 s + activity recognition IN_VEHICLE/ON_BICYCLE + accel shake veto
- [x] Health Connect / HealthKit 15-min UTC bucket dedup (max per bucket), synced every 15 min
- [x] UTC ledger (drift) with per-row offset; travel-proof local days; Streak Shield auto-deploy
- [x] ~~Android foreground service (type `health`) + persistent notification~~ removed in 1.0.1+2 (Play requires a YouTube demo for FOREGROUND_SERVICE_HEALTH; user chose to skip the video). The hardware counter keeps counting while the app is closed; the backlog is credited on next open and spread evenly over the gap (`spreadBacklog`). 1-tap OEM battery wizard kept (native MethodChannel in MainActivity.kt)
- [x] Unit tests: `test/pedometer_core_test.dart` — 20/20 pass
- Note: `disable_battery_optimization` removed (abandoned, breaks AGP 9) — replaced by native intents.
- **[VERIFIED PASS] 2026-11-17T11:10Z** (on-device behaviour pending Phase 7)

## Phase 4: Ethical AdMob
- [x] `google_mobile_ads` configured (Android manifest placeholder, iOS GADApplicationIdentifier via xcconfig)
- [x] Rewarded video only on "Watch Video to Unlock (30s)" / trail "Unlock" → grants 1x Streak Shield or 24h Trail Pass only when reward earned
- [x] Zero interstitial / app-open ads; offline / no-fill fallback message
- [ ] Real AdMob app id + rewarded unit ids (currently Google TEST ids) — needs user
- **[VERIFIED PASS — test ids] 2026-11-17T11:10Z**

## Phase 5: iOS readiness + WidgetKit
- [x] Podfile `platform :ios, '15.0'`; Info.plist motion/health/background/GAD/ATT keys; Runner.entitlements (HealthKit + App Group); deployment target 15.0
- [x] Swift WidgetKit sources: 2x2 Small Tangerine + 4x2 Bento (interactive +250 ml App Intent on iOS 17)
- [ ] Add widget extension target in Xcode + `flutter build ios --config-only --no-codesign` — **requires macOS** (see `ios/AeroStepWidget/README_XCODE_SETUP.md`)

## Build
- [x] `flutter analyze` — no issues
- [x] `flutter build apk --debug` — OK (compileSdk 37, AGP 9, Kotlin non-incremental for cross-drive Windows builds)

## Phase 6: GitHub push + Pages privacy policy / app-ads.txt
- [x] Public repo: https://github.com/sunilkumar101/aerostep_ai (lib/, android/, ios/, assets/, docs/)
- [x] GitHub Pages from `main:/docs` — `curl -I` HTTP 200:
  - Privacy Policy: https://sunilkumar101.github.io/aerostep_ai/privacy-policy.html
  - Terms: https://sunilkumar101.github.io/aerostep_ai/terms.html
  - app-ads.txt: https://sunilkumar101.github.io/aerostep_ai/app-ads.txt
- [ ] Replace `SUPPORT_EMAIL_PLACEHOLDER` in privacy policy / terms — needs user
- [ ] AdMob requires app-ads.txt at the domain ROOT (`https://sunilkumar101.github.io/app-ads.txt`) → needs a `sunilkumar101.github.io` user-site repo + real publisher ID — needs user
- **[VERIFIED PASS — URLs live] 2026-11-17**

## Phase 7: USB device QA + signed .aab
Device: OPPO CPH1937 (A9 2020), ColorOS, Android 11 / API 30, hardware step counter + accelerometer.
- [x] 1. Real walk test — 100 counted steps → app +96 (hardware sensor 96%, gate rejected 0 of the steps the sensor reported). Ring, notification and widget data agree.
- [x] 2. 15 s hand-shake test — count unchanged (86 → 86).
- [x] 3. Locked-screen walk — foreground service (type `health`) survived; screen-off batches credited via backlog logic (106 → 384).
- [x] 4. 1-Tap OEM battery — `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` dialog shown; app now on deviceidle whitelist. ColorOS 11 AutoStart intent added.
- [x] 5. Light + Warm Espresso dark — all main tabs, sub-views, coach, unlock, widgets captured on device (`build/device_shots/`, not committed); no overflow / Flutter errors in logcat.
- [ ] 6. Health Connect — "Sync watch steps" card detects Health Connect is NOT installed on this phone and offers Install. Permission + dedup on device pending user installing Health Connect. (Dedup logic covered by unit tests.)
- [x] 7. AdMob rewarded (Google TEST ad) — played, reward callback fired, Streak Shields 2 → 3.
- [x] 8. Home widget — 2x2 widget pinned via in-app button; provider instance registered; widget data (steps/goal/kcal) populated; service now refreshes widgets while UI is closed.
- [x] logcat: no FATAL / `E flutter` from AeroStep during the session.
- [x] Upload keystore generated (`android/upload-keystore.jks` + `android/key.properties`, git-ignored — BACK THESE UP).
- [x] Signed `build/app/outputs/bundle/release/app-release.aab`.

Bugs found on device and fixed:
- Screen-off step batches were rejected as impossible cadence → backlog credit by elapsed interval.
- Accelerometer zero-crossing cadence (~2 peaks per step) was vetoing real walking → veto now only on violent motion (RMS > 8 m/s²; walking measured 1.4–3.6).
- Activity recognition failed in the service isolate (needed an Activity) → check permission via permission_handler, listen to stream directly.
- `disable_battery_optimization` broke AGP 9 → native MethodChannel in MainActivity.
- **[VERIFIED PASS — 7/8 on device; Health Connect pending install] 2026-11-17**

## Phase 8: ASO metadata
- [x] Ahrefs keyword research (US + global): head terms pedometer 19k, step counter 9.5k, step tracker 4.6k, walking app 2.6k; low-KD long tail listed in `store_assets/aso_keyword_research.md`
- [x] Title `AeroStep: Pedometer & Step AI` (29/30)
- [x] Short description (77/80)
- [x] Full description (3,007/4,000), only shipped features, Play policy guardrails (no "best"/competitor names/unverifiable claims)
- [x] Saved `store_assets/aso_metadata.json` (+ release notes, contact email, privacy URL)
- Note: Squads leaderboard/chat, Virtual Trail progress, Meal Snap and Pro are UI demos without a backend and are deliberately NOT advertised.
- **[VERIFIED PASS] 2026-11-17**

## Phase 9: Store visual assets + promo video
- [x] App icon 512x512 32-bit PNG (`store_assets/play/icon_512.png`): charcoal tile, tangerine stride ring, cyan live dot
- [x] Feature graphic 1024x500 24-bit PNG (`store_assets/play/feature_graphic_1024x500.png`)
- [x] 8 framed phone screenshots 1080x1920 24-bit PNG (`store_assets/play/screenshots/`), rendered from the real app UI in demo mode: home, tracker light+dark, analysis, live walk, trends, step bingo, coach, widgets
- [x] Launcher icons replaced (Android adaptive + legacy mipmaps, iOS AppIcon) via flutter_launcher_icons
- [x] Fonts bundled offline (`assets/google_fonts/`, OFL licenses registered)
- [x] 30 s 1920x1080 60 fps promo (`store_assets/play/promo_video_30s_1080p60.mp4`), HyperFrames project in `store_assets/promo_video/`
- Notes: Trails progress / squads leaderboard left out of screenshots (demo data, see Phase 8). Video is silent (no licensed music supplied). YouTube upload not done; it needs your OK.
- Re-render: `flutter test --dart-define=AERO_DEMO=true tool/store_assets_render_test.dart && python tool/flatten_store_pngs.py`
- [x] ffprobe: h264 1920x1080, 60/1 fps, 1800 frames, 30.0 s, 18 MB
- **[VERIFIED PASS] 2026-11-17**

## Phase 10: Play Console submission
Developer account: "Chanchal Raj" (personal), signed in as skkhatri2024@gmail.com. App id 4972816001408606107.
- [x] App created: "AeroStep: Pedometer & Step AI", com.sunilkhatri.aerostep, en-US, App, Free (Developer Program Policies + US export laws accepted with user approval)
- [x] Main store listing saved: short + full description, 512 icon, 1024x500 feature graphic, 8 phone screenshots (ordered)
- [x] App content (10/10): Privacy policy URL, Ads = yes, Sign-in = none restricted, Target audience 18+, Government = no, Financial = none, Advertising ID = yes (ads + fraud prevention), Health = Activity & fitness + Nutrition & weight, Data safety (AdMob: approx location, app interactions, crash logs, diagnostics, device IDs; encrypted; no accounts), Content rating (IARC accepted with user approval) → ESRB E, PEGI 3, USK 0, IARC 3+
- [x] Signed release .aab rebuilt with all fixes (versionCode 1, upload-key SHA-256 DC:90:8F:B2…:2B:90)
- [x] .aab uploaded by user to Internal testing draft release (1 (1.0.0), API 26+, target SDK 36, 16.1 MB install); release notes set; draft saved. Preview: 0 errors, 1 warning (no testers yet). NOT published.
- [x] Health apps declaration completed incl. Health Connect permission justifications (READ_STEPS, ACTIVITY_RECOGNITION)
- [x] Store settings: category Health & Fitness; contact email + website
- [x] Internal testing release 1 (1.0.0) published to tester list 'AeroStep owner' (owner email only)
- [x] Closed testing - Alpha: all countries, testers 'AeroStep owner', draft release with v1 + notes
- [x] Foreground service declaration blocker resolved by removing the service: v1.0.1 (versionCode 2) drops FOREGROUND_SERVICE, FOREGROUND_SERVICE_HEALTH, POST_NOTIFICATIONS, RECEIVE_BOOT_COMPLETED and flutter_foreground_task. Privacy policy section 3 and the full description updated (no notification claim). 40/40 tests pass.
- [x] v1.0.1 (2) uploaded (by user); Internal testing release 2 (1.0.1) published to 'AeroStep owner'; Closed testing Alpha release 2 (1.0.1) saved with 0 errors. Foreground service declaration now lists no permissions.
- [x] Store listing full description updated in Console (3022 chars, no notification claim); AI asset declaration "Don't label assets" saved by user (all graphics are rendered app UI)
- [x] Closed testing testers: added email list 'Internal Testers' (23) with user approval (plus 'AeroStep owner'); review restarted to include it
- [x] v1.0.1 device QA (Oppo CPH1937, release APK): app force-stopped at 24 steps, user walked ~50 with app closed, reopened → 86 (+62, credited on reopen). Limitation: right after install, steps before the first sensor event with the app open are not counted (no baseline yet); first test lost ~100 steps this way.
- [x] 2026-11-17: 15 changes sent to Google for review (user approved "Send for review now"). Status: Changes in review.
- [ ] Testers list + closed test (personal accounts: 12+ testers for 14 days before production access)
- [ ] Real AdMob app/ad-unit ids before production (AdMob signup pending); trader status (account owner)
- [x] "Send for review" in Publishing overview, with explicit user go-ahead

## v1.0.2 update (2026-11-18)
- [x] Reset today's counter to 0 (keeps history, Undo, expires at midnight); share 4:5 progress image (Instagram/Facebook via system share sheet)
- [x] Header shows the user's own editable name + initials (no hardcoded name/photo)
- [x] Squads: fake members/chat removed; local friends list ranked against real weekly steps
- [x] Stride AI via Gemini API (gemini-3.5-flash-lite, fallback gemini-flash-lite-latest, then offline coach); one-time consent; key in git-ignored secrets.json (--dart-define-from-file); Android package/cert headers sent for key restriction
- [x] Device QA on Oppo CPH1937: name edit, share sheet (Instagram/Facebook shown), reset 630→0→Undo 630, Gemini reply grounded (9,370 left ≈ 86 min), Squads empty state
- [x] Privacy policy updated (AI Coach data to Gemini); Data safety: Fitness info + Other user-generated content (collected + shared, optional, app functionality)
- [x] Store screenshots re-rendered (sample name "Alex Morgan", new Squads) and uploaded in order; full description updated
- [x] Closed testing 1.0.1 approved by Google (available to testers since 2026-11-17)
- [x] Closed testing release 3 (1.0.2) + listing + Data safety sent for review (4 changes)
- [ ] User: restrict Gemini key in Google Cloud to com.sunilkhatri.aerostep + SHA-1 C5:25:A5:6C:DF:92:F4:F8:FB:C2:19:12:66:BF:78:63:91:37:5A:7B (Play signing) and 31:2C:88:82:1C:A2:FC:91:63:ED:BB:59:BE:11:D2:A0:52:75:1B:6F (upload)
- [ ] Consider Gemini paid tier (free-tier data may be used by Google for model improvement)

## v1.0.3 accuracy update (2026-12-13) - submitted to Closed testing
- [x] Fixed: every step was lost when the sensor delivered readings 3.5-6 s apart (simulation: 0% -> 98%+)
- [x] Fixed: steps lost when Android labelled a machine walk as cycling / driving. Steady rhythm overrides it (105 spm vehicle, 125 spm bicycle, 20 s); slower steady steps are held and the user is asked on Home
- [x] Fixed: running rejected by the shake filter; tilt reports no longer lift a ride block; live count held back at high cadence
- [x] Fixed: Health Connect watch + phone steps were added together (now the larger source per 15 min)
- [x] New: workout types Walk, Run, Treadmill, Elliptical, Cycling; 2024 Compendium calories; machine distance/steps entry (treadmill distance teaches stride); saved history (DB schema v2 with migration test); session survives app kill
- [x] Removed invented readings: "L 50.1 / R 49.9", "Balance 49.8% L", "+12%", "GPS ASSIST", "Voice Coach Active"
- [x] 65 tests pass, analyze clean. Oppo CPH1937: upgrade from 1.0.2 kept data, treadmill/cycling start, kill + restore
- [ ] Real machine test by the user (treadmill / elliptical / bike) before Production
- [x] Every invented reading removed, at the owner's request (heart rate, elevation, VO2, readiness, foot pressure, pronation, balance, gait scan, recovery story, change badges, month/year charts, 68% trail, hikers now, pre-ticked bingo, AeroPoints, deficit, watch sync). This departs from the Stitch copy in CLAUDE.md on purpose
- [x] Real sources instead: `lib/core/state/step_history.dart` (400 days). Trails start at 0 km and save progress; bingo ticks itself from steps and workouts; trends use real months
- [x] `test/honest_data_test.dart` fails the suite if such a reading comes back
- [x] Weight can be entered (header > profile); calories assumed 70 kg for everyone before
- [x] AI consent lists everything that is sent and is asked again; privacy policy matches. Water no longer carries over past midnight
- [x] Pro card says it is planned and cannot be bought
- [x] 141 tests pass; every tab checked on Oppo CPH1937
- [x] Store screenshots re-rendered and listing text checked against the new screens
- [x] Competitor research: `reports/Pedometer app competitor gaps.md` (local only, git-ignored)
- [x] Dock tabs show their names; Settings screen (gear on Home): profile, goal, step length, pause counting, add/remove steps, walk and water reminders, backup / restore / CSV, version
- [x] Android cloud backup of activity data switched off, as the policy and listing promise; phone-to-phone transfer still works and no longer counts another phone's sensor total
- [x] On device: reminder arrived on time with the app in the background, backup reaches the share sheet, file picker opens. NOT checked on device: picking a real file to restore (logic covered by tests)
- [x] Store screenshots, feature graphic, full description (under 4,000 characters) and privacy policy updated for 1.0.3; signed `app-release.aab` (versionCode 4) built
- [ ] Promo video still shows the old screens; re-render before using it
- [x] 1.0.2 approved by Google and available to testers
- [x] 1.0.3 (versionCode 4), full description, 8 screenshots and feature graphic submitted from Publishing overview on 2026-12-13 (4 changes), at the owner's request, before the machine test
- [ ] Production access: 12 testers opted in, 10 of 14 continuous days done as shown in Play Console on 2026-12-13; then "Apply for production" (Dashboard)

## v1.0.4 widget fix (2026-12-17)
- [x] Home-screen widgets showed "An error occurred when loading widget" (reported by a tester). Cause: plain `<View>` spacers, which RemoteViews cannot inflate (`InflateException ... Error inflating class android.view.View` in logcat). Replaced with `FrameLayout`
- [x] `test/widget_layout_test.dart` fails if a widget layout uses a view RemoteViews cannot show (fails on the old layout, passes now)
- [x] Oppo CPH1937: error reproduced on 1.0.3; on 1.0.4 the 4x2 Bento widget shows steps, kcal, water and +250ml works; 2x2 widget shows steps and %. Test widgets removed afterwards
- [x] analyze clean, 142 tests pass; signed `app-release.aab` versionCode 5 / 1.0.4
- [x] 1.0.3 approved and available to testers since 2026-12-13
- [x] 1.0.4 (versionCode 5) sent for review in Closed testing on 2026-12-17
- [ ] Production access: closed-test conditions met (12 testers, 14 days), but "Apply for production" is owner-only. Owner is the Chanchal Raj account; skkhatri2024@gmail.com (the account used here) cannot apply

## v1.0.5 right day, live widgets, real ads (2026-12-30)
- [x] Fixed: opening the app after days showed old steps as today's. The phone counter only gives a total, which was averaged over the whole gap. Steps recorded by Google Play services (Recording API on mobile, 10 days, no account, on device) now put each step on the day and hour it was walked; without it the estimate skips the night
- [x] Fixed: a resumed app kept the last count until the next step (Android sends no sensor events in the background). The counter is read again on resume
- [x] Fixed: phone restarts are noticed by boot count, not only when the counter is lower; steps before a restart come from the recording
- [x] Fixed: widgets kept an undated number for days. They now belong to a day, start at 0 after midnight, and add recorded steps every ~15-30 min while the app is closed. Goal, weight and step-length changes reach the widget; cadence (always stale) replaced by distance
- [x] Health Connect catches up on up to 30 missed days instead of 2; water restarts at midnight while the app is open
- [x] New card on Home when the permission is off or the phone has no step sensor (it silently showed 0)
- [x] Release builds use our AdMob app id and rewarded unit; Google consent (UMP) is asked before ads where required
- [x] `test/backlog_test.dart`, `test/ad_ids_test.dart`; privacy policy section 3 updated
- [x] Play services without its Body sensors permission no longer posts "Google Play services error"; a card on Home explains it and opens the setting
- [x] Fixed: crash when the app was opened within seconds of an update (WebView data folder still held by the old process), `WebViewDirGuard`
- [x] Phone test (Oppo CPH1937, Android 11): 4x2 widget went 214 to 339 with the app closed, app and widget both showed 352 after a phone restart, water button works

## v1.0.6 ad privacy choices (2026-12-30)
- [x] Settings has "Ad privacy choices" where the law requires it (Europe, UK, Switzerland); nobody else sees it
- [x] The consent form opens when the user taps "Watch Video", no longer on launch over the welcome pages
- [x] The Europe message is published in AdMob ("AeroStep EU consent")
- [x] `test/ad_consent_test.dart`
- [x] Phone test (Oppo CPH1937, Android 11), Europe and normal region: no form on launch, no ad before the answer, refusing still works, choice changed from Settings
