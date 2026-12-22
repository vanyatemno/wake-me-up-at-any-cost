# Wake Window: an alarm for people who struggle to get up

You set two times:

- **Start waking**: when the first alarm rings (for example 07:00)
- **Up by**: your deadline, when you must be out of bed (for example 07:30)

Between them, the phone rings every few minutes. The alarms get more urgent as the deadline gets closer, and one last alarm rings at the deadline itself. Tapping **Stop** on a single alarm silences only that one. To cancel the rest of the morning (switching the alarms off doesn't), you open the app (the **I'm up** button on the alarm does that) and solve three quick math problems. You either type the answers, or (the **Fingers** check) every answer is 1 to 5 and you hold up that many fingers to the front camera. Each morning is logged as on time, late or missed, and the app keeps an on-time streak.

**Sleep goals.** You also set how much sleep you want (**Ideal sleep**, 8 h by default) and the least you can live with (**At least**, 6 h). The app works out when to go to bed for each: **Go to bed by** and **Latest bedtime**. Sleep is counted up to your first alarm, not your deadline, because the first alarm is what wakes you.

**Lock-screen banner.** In the evening, a banner on the Lock Screen (and in the Dynamic Island) counts down to your ideal bedtime, then to your first alarm. Once even falling asleep right away would give you less than your minimum, it turns orange and offers two buttons: **Sleep 6 h** (move the alarm so you still get your minimum) and **+30 min**. A notification with the same two buttons arrives at that moment too. A move shifts the whole window, first alarm, deadline and every alarm in between, **for that one morning only**. In the app, **Move tomorrow's alarm** on the Today screen opens a sheet with more choices (+15, +30, +1 h, a custom time up to 3 h later) and **Undo move**.

**Four screens**, behind a tab bar at the bottom: **Today** (the next alarm, tonight's countdown to bedtime, the streak), **Alarm** (the window, how often it rings, the days, a test run), **Sleep** (the goal, bedtimes, the banner) and **History** (the streak, the last 7 days, recent check-ins).

The app uses **AlarmKit** (iOS 26), Apple's framework for real alarms in third-party apps. These alarms ring even when the phone is on silent or in a Focus mode, and they show on the Lock Screen like the built-in Clock alarms.

## Files

Three targets: the app (`WakeWindow`), a widget extension (`WakeWindowWidgetsExtension`) that only draws the lock-screen banner, and the unit tests (`WakeWindowTests`). Files in `Shared/` are compiled into the app and the extension.

| File | What it does |
|---|---|
| `WakeWindow/WakeWindowApp.swift` | App entry point. Resyncs the alarms every time the app comes to the foreground, refreshes the banner when it leaves, and runs the background refresh |
| `WakeWindow/AppDelegate.swift` | Receives the below-minimum notification's buttons, even when iOS launches the app in the background for them |
| `WakeWindow/Models.swift` | The plan (times, interval, days), mornings, one-day moves (`MorningMove`, `MorningShift`), check-ins |
| `WakeWindow/Storage.swift` | Saves the state as JSON files that can be read even before the first unlock after a restart |
| `WakeWindow/AlarmSync.swift` | Pure logic: which mornings matter now, and which alarms a sync adds and cancels |
| `WakeWindow/DueCheck.swift` | Pure logic: which morning needs the wake-up check |
| `WakeWindow/ExtraTime.swift` | Asks iOS for time to finish setting the alarms after the app leaves the screen |
| `WakeWindow/PrivacyInfo.xcprivacy` | Privacy manifest: the app collects nothing, and why it uses `UserDefaults` and the system uptime. The App Store requires it |
| `WakeWindow/WakeModel.swift` | Turns the plan into AlarmKit alarms, cancels them after a check-in, moves one morning, feeds the banner |
| `WakeWindow/SleepBanner.swift` | The banner's controller: starts, updates and ends the Live Activity, schedules the notification and the background refresh, runs the 3-minute preview |
| `WakeWindow/Design/DesignSystem.swift` | The iOS 15 look: colors and sizes (`Theme`), the page layout with its large title, cards, buttons, and the classic switch, segmented control and stepper |
| `WakeWindow/Views/RootView.swift` | The tab bar and the four screens; shows the wake-up check full screen; debug launch arguments |
| `WakeWindow/Views/TodayView.swift` | Today: alarms-blocked card, next alarm (with the on/off switch), tonight's countdown and **Move tomorrow's alarm**, streak |
| `WakeWindow/Views/AlarmView.swift` | Alarm: start and deadline (wheel picker sheet), window length, ring interval, days, how the wake-up check is answered, test run |
| `WakeWindow/Views/SleepView.swift` | Sleep: ideal and minimum sleep, bedtimes, the lock-screen banner's settings and preview |
| `WakeWindow/Views/HistoryView.swift` | History: on-time streak, the last 7 days, recent check-ins |
| `WakeWindow/Views/WindowTimeline.swift` | The bar with a dot for every alarm, from the first one to the deadline |
| `WakeWindow/Views/Formatting.swift` | How times and days are written ("7:00", "Tomorrow", "Weekdays") |
| `WakeWindow/MoveMorningSheet.swift` | Move just the next morning: quick moves, custom time, undo |
| `WakeWindow/AlarmStoppedIntent.swift` | The Stop button on a ringing alarm: ends the night's banner and asks for the next one, without opening the app |
| `WakeWindow/ImUpIntent.swift` | The "I'm up" button on a ringing alarm, which stops it and opens the app on the check |
| `WakeWindow/WakeChallengeView.swift` | The full-screen wake-up check (3 math problems), typed or with fingers; `MathProblem` |
| `WakeWindow/HandCheck/WakeCheckSettings.swift` | The check's settings (keypad or fingers, keypad fallback), camera permission |
| `WakeWindow/HandCheck/FingerCounting.swift` | Pure geometry: counts raised fingers from a hand's 21 joints (`FingerCounter`), and turns a held count into an answer (`HoldTimer`) |
| `WakeWindow/HandCheck/HandCamera.swift` | The front camera and Vision's hand-pose request, about 15 frames a second; the camera preview |
| `WakeWindow/HandCheck/HandAnswerView.swift` | The fingers answer: preview, count ring, status line, keypad fallback |
| `WakeWindow/HandCheck/ScreenLight.swift` | Full screen brightness while the camera runs, and back to the user's afterwards |
| `WakeWindowTests/` | Unit tests (Swift Testing) for the sync, the wake-up check, saving, the problems, the finger counting, the hold timer and the settings |
| `.github/workflows/ci.yml` | CI: builds the app and runs the unit tests on GitHub's macOS runners (see [Continuous integration](#continuous-integration)) |
| `Shared/SleepGoal.swift` | Sleep goal (ideal and minimum hours) and one night's bedtimes and phases. Foundation only |
| `Shared/SleepActivityAttributes.swift` | What the Live Activity shows: the night, the goal, the deadline, how far the morning was moved |
| `Shared/MoveAlarmIntent.swift` | The banner's **Sleep 6 h** / **+30 min** buttons. iOS runs them in the app's process, without opening it |
| `WakeWindowWidgets/WakeWindowWidgetsBundle.swift` | The extension's entry point |
| `WakeWindowWidgets/SleepLiveActivity.swift` | The banner on the Lock Screen and in the Dynamic Island |

## What you need

- A **Mac** with **Xcode 27 or newer** (free on the Mac App Store). The app still runs on iOS 26.1, but it calls one iOS 27 API when it's available, and only Xcode 27 can build that.
- An **iPhone on iOS 26.1 or newer**, and a USB cable
- An **Apple ID**. A free one is enough to run the app on your own phone.

## 1. Open the project

1. Open `WakeWindow.xcodeproj` in Xcode.
2. Select the project, then for **both** targets (**WakeWindow** and **WakeWindowWidgetsExtension**) open **Signing & Capabilities** and choose your Apple ID as the Team. If it isn't listed, add it under **Xcode → Settings → Accounts**. It shows up as "(Personal Team)". Xcode signs the extension automatically, like the app.
3. If `com.ivan.WakeWindow` is taken for your team, change the app's bundle identifier, and change the extension's to the same thing followed by `.Widgets`.

## 2. Settings that are already in place

You don't need to add these, but they explain why things work:

1. **Alarms.** `WakeWindow/Info.plist` has `NSAlarmKitUsageDescription`. Without it AlarmKit refuses to schedule anything.
2. **The banner.** It also has `NSSupportsLiveActivities` (the Live Activity), `UIBackgroundModes` → `fetch` and `BGTaskSchedulerPermittedIdentifiers` → `com.ivan.WakeWindow.sleepRefresh` (the background refresh). `WakeWindowWidgets/Info.plist` marks the extension as a WidgetKit extension.
3. **The fingers check.** `NSCameraUsageDescription` explains the camera. The app asks for it when you pick **Fingers** on the Alarm tab, so the prompt doesn't first appear at 7 am.
4. **Minimum iOS version:** 26.1, for both targets.
5. **The look.** `UIDesignRequiresCompatibility` asks iOS for the pre-iOS 26 design. It's only a fallback: Apple is phasing the key out, and the app draws its own controls anyway (see [Design](#design)).

## 3. Run it on your iPhone

1. Connect the iPhone with the cable. Unlock it and tap **Trust** on the phone.
2. On the iPhone, open **Settings → Privacy & Security → Developer Mode** and turn it on. The phone restarts. The option only appears after the phone has been connected to Xcode once. If you don't see it, do step 3 first and come back.
3. In Xcode's toolbar, pick your iPhone as the run destination and press **⌘R**.
4. The first time, the phone may say the developer is untrusted. Go to **Settings → General → VPN & Device Management**, tap your Apple ID, and choose **Trust**. Then press ⌘R again.
5. When the app asks for permission to schedule alarms, tap **Allow**. Then allow notifications: they bring the below-minimum alert. The wake-up alarms start switched off: set your times on the **Alarm** tab, then turn them on. The first time a banner appears on the Lock Screen, iOS asks whether to allow Live Activities from Wake Window: tap **Allow**.

After the first run, you can drop the cable: in **Window → Devices and Simulators**, tick **Connect via network**.

> **Free Apple ID limits:** an app installed this way stops opening after **7 days**. Just press ⌘R again to reinstall it. Your settings are kept. A paid Apple Developer Program membership ($99/year) removes this limit and is needed for TestFlight and the App Store.

## 4. Test plan

Run these on the real phone. The Simulator is fine for the UI, but use the phone to test alarms ringing.

1. **Quick test.** On the **Alarm** tab, tap **Test now: 3 alarms, 1 min apart**. The card then shows when the first alarm rings, with a countdown; **Restart test** starts over. Lock the phone and switch it to silent. After 1 minute it should ring with "Good morning…".
2. Tap **Stop**. The next alarm should still ring a minute later. Stopping one alarm doesn't cancel the chain.
3. On the second alarm, tap **I'm up**. The ringing should stop and the app should open on the math check. Solve it. The third (deadline) alarm should **not** ring.
4. **Late check-in.** Run the test again, stop all 3 alarms, then open the app. The check should appear and log you as late.
5. **Real morning.** Set a window for tomorrow, and check that the **Next alarm** card on Today says "Tomorrow · N alarms". Then try it for real.
6. **Sleep goal.** With the first alarm at 07:00, on the **Sleep** tab set **Ideal sleep** to 8 h and **At least** to 6 h. **Bedtimes** should say **Go to bed by** 23:00 and **Latest bedtime** 01:00. Raise **At least** past 8 h: **Ideal sleep** should follow it up. Lower **Ideal sleep** below **At least**: the minimum should follow it down. Quit and reopen the app: the goal and your alarm settings should both still be there.
7. **Preview banner.** On the **Sleep** tab, tap **Preview lock-screen banner** and lock the phone. Within 3 minutes the banner should go through: moon and "Bedtime for your 8 h" (1 minute), bed and "Wake-up in" (1 minute), then orange "Under your 6 h minimum" with **Sleep 6 h** and **+30 min**, plus a "Preview." notification with the same buttons. Tap **+30 min**: the banner should say "Moved to … (+30 min)". Your real alarms don't change. The preview ends after 5 minutes. (While the app is suspended, the banner redraws only at its stale time, which iOS may deliver up to about a minute late. Wake the phone or open the app if a phase change seems late.)
8. **Move from the banner (real night).** Set **Ideal sleep** and **At least** so that tonight is already below your minimum, for example the first alarm in 5 hours with a 6 h minimum. Open the app, then lock the phone. The banner should show the two buttons. Tap **+30 min**: the banner should say "Moved to … (+30 min)", and in the app the **Next alarm** card should show "Moved +30 min, just this morning". Only that morning changes: the following mornings keep the planned time. The day after, the move is gone.
9. **Move from the notification.** Same setup, but move the latest bedtime a few minutes into the future instead. When "Under 6 h of sleep left" arrives, long-press it and tap **Sleep 6 h**. The first alarm should move to now + 6 h, rounded up to 5 minutes.
10. **Move from the app, and undo.** On Today, tap **Move tomorrow's alarm** (orange once you're below your minimum). Try **+15 min**, then pick a custom time with the wheel and tap **Move first alarm to …**. The times at the top should follow. Tap **Undo move**: everything should go back to the plan. A move can't go more than 3 h past the planned time; the sheet says so if you try.
11. **Fingers check.** On the **Alarm** tab, under **Wake-up check**, pick **Fingers** and allow the camera. Start a test run and tap **I'm up**. Every answer is 1 to 5: hold up that many fingers to the front camera. The ring fills over a second, then the next problem appears. Lower your hand between answers. Hold a wrong count: "Not quite" appears, the problem changes and the camera pauses for 3 seconds. Try it in a dim room too: the screen goes to full brightness to light your hand. Leave it for 2 minutes without a hand: the camera turns off and the phone can lock again; **Turn the camera on** brings it back, and so does locking and unlocking the phone. After 20 seconds without a hand, or 3 wrong answers, **Type the answers instead** appears (with the setting below on). In a debug build, the row of letters under the status (T I M R L) shows which fingers the app counts.
12. **Camera off.** In **Settings → Apps → WakeWindow**, turn the camera off. With **Keypad if the camera fails** on, the check opens on the keypad. With it off, the check shows **Open Settings** only, and the Alarm tab warns that the check can't be solved.
13. **Edge cases:** Focus/Do Not Disturb on, the phone locked for hours, the app swiped away from the app switcher, and the phone restarted overnight without being unlocked.

For the Simulator, debug builds understand these launch arguments:

| Argument | Effect |
|---|---|
| `-skipNotificationPrompt YES` | Skips the notification permission prompt, which nobody can tap away in a screenshot run |
| `-previewBanner YES` | Starts the preview banner on launch |
| `-initialTab today\|alarm\|sleep\|history` | Opens on that tab |
| `-scrollToBottom YES` | Opens every page scrolled to its end |
| `-showMoveSheet YES` | Opens the "Move just this morning" sheet (it shows "No upcoming alarm" while alarms aren't allowed) |
| `-showChallenge YES` | Shows the wake-up check for a test morning |
| `-wakeCheckMethod keypad\|fingers` | The wake-up check uses this method, whatever the setting says |
| `-fakeFingers YES` | The fingers check shows count buttons instead of the camera, which the Simulator doesn't have |

For example: `xcrun simctl terminate booted com.ivan.WakeWindow; xcrun simctl launch booted com.ivan.WakeWindow -skipNotificationPrompt YES -initialTab sleep`.

The unit tests run in the Simulator: `xcodebuild test -project WakeWindow.xcodeproj -scheme WakeWindow -destination 'platform=iOS Simulator,name=<a simulator>'`, or **⌘U** in Xcode. Terminate first: iOS may have relaunched the app in the background without the arguments. The Dynamic Island only appears in `xcrun simctl io <device> screenshot --mask=black` screenshots.

If something doesn't ring, check that alarms are allowed for WakeWindow in **Settings → Apps → WakeWindow**. Then run the app from Xcode and read the red error line in the app, or the Xcode console.

## Continuous integration

GitHub Actions (`.github/workflows/ci.yml`) builds the app and the widget extension and runs the unit tests in the Simulator. It runs on every pull request, on every push to `alpha` and `main`, and on demand (**Actions → CI → Run workflow**). Changes that only touch Markdown or `IconConcepts/` are skipped, and a new push to a pull request cancels the run still going.

- **Runner:** `xcode-27`, GitHub's standard macOS image with Xcode 27. The `macos-26` images only have Xcode 26, which can't build the app. The workflow pins Xcode 27.3 (the same build, 27C47, as on the Mac) and tests on an iPhone 18 Pro simulator. Signing is off (`CODE_SIGNING_ALLOWED=NO`), so it needs no certificates or secrets.
- **Cost:** the repository is private, so macOS minutes come out of the free plan's included usage: $12 a month, about 190 macOS minutes at $0.062 a minute. It resets every month. Without a payment method on the account, runs stop when it runs out instead of being billed. Each run is capped at 25 minutes.
- **When it fails:** errors show up as annotations on the pull request, and the run keeps the test results (`TestResults.xcresult`, which opens in Xcode) for 7 days.
- **The same check on the Mac:** `xcodebuild test -project WakeWindow.xcodeproj -scheme WakeWindow -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGNING_ALLOWED=NO`.

## How it works

- Every time the app opens, `WakeModel.syncAlarms()` keeps the **next 3 mornings** scheduled as AlarmKit alarms. It adds the missing ones, then cancels alarms that no longer match your plan. An edit is synced after a moment, or right away when the app leaves the screen.
- Each morning is a chain: `start, start + interval, …, deadline` (at most 15 alarms). Times that can't be set (too many alarms, a deadline before the start) leave the last alarms that could in place, and the app says so.
- **Time zones.** Alarms less than 23 hours away are set as a time on the clock (AlarmKit's `.relative`), so 07:00 stays 07:00 when you fly overnight. AlarmKit takes only an hour and a minute for those, so alarms further ahead are set for a fixed moment, and the next sync that finds them within 23 hours replaces them. After a long flight west, the next 07:00 can be a day too early; the sync then sets those alarms for a fixed moment again. After a flight east, a fixed alarm that the app didn't get to replace rings late, and its morning keeps those times until its check is solved. Test runs are always fixed.
- After each sync the app counts the alarms AlarmKit really took. If some couldn't be set, Today and Alarm say "Only 5 of 7 alarms could be set", with the reason.
- Once a morning's first alarm has rung, that morning keeps its times until the check is solved or its hour of late check-in is over. Switching the alarms off, or changing the times or days, applies after that. A window picked for later the same day is set right away, next to the one that's ringing. Today and Alarm say so, with a **Solve the check** button.
- An alarm nobody stops keeps ringing. When the next one starts while the app is running, the app stops the older one, so the newer, more urgent one is heard and shown.
- Solving the check calls `completeCheckIn`, which cancels that morning's remaining alarms and saves the check-in. A check-in counts for the window it was made in, and as a late one for an earlier window that day that was still waiting for its check. Change the plan to start again after that window's deadline, and it rings the same day. These are times on the clock, so a morning solved in Sydney doesn't ring again when you land in Los Angeles before 07:00 on the same date. A missed one does.
- A morning whose alarms rang and whose check wasn't solved within an hour after the deadline is recorded as missed: a red ✕ in the history, and the end of the streak. It's recorded at the next sync. Days without alarms (switched off, not allowed, the app not opened for so long that none were set) don't count. Taking the permission away after a morning rang doesn't undo it: it still counts, unless the app can't tell whether it rang.
- **The fingers check.** `HandCamera` runs the front camera and Vision's `VNDetectHumanHandPoseRequest` on about 15 frames a second, on the phone; frames are never stored. `FingerCounter` counts a long finger as raised when it's about straight (150° or more at the middle knuckle) and its tip is clearly farther from the wrist than that knuckle. The thumb counts when it's straight, points away from the little finger and is clear of the index finger. A finger Vision can't see clearly (a folded tip hidden behind the palm) counts as lowered, unless what Vision guesses for it looks raised: then the reading is unknown. Only distances and angles are used, so a turned or distant hand counts the same. `HoldTimer` turns a count of 1 to 5 held for a second into an answer, ignores a fist, and won't judge the same count twice until the hand changes. A wrong answer brings a new problem and a 3-second pause, so guessing is slower than solving. The problems are built backwards from an answer of 1 to 5: `47 − 43`, `36 ÷ 9`, `7 × 8 − 53`, `23 + 19 − 38`. When the check falls back to the keypad, the problems left become keypad problems, since the keypad has no pause and 1 to 5 could be guessed by tapping.
- **Saved state.** `Storage` keeps each piece of the state in its own JSON file in Application Support, without file protection. iOS can start the app before the phone's first unlock after a restart; protected data would look missing then, and the app would replace the real alarms with defaults. State saved by older versions is copied over from `UserDefaults`.
- The check's settings are saved under their own key (`wakeCheck`), like the sleep goal, so older plans still load.
- The check opens automatically if you open the app from 30 minutes before your first alarm until 1 hour after your deadline. So if you wake up early, you can cancel the chain before it starts. An alarm set less than 30 minutes ahead opens the check only once it rings, and a morning whose alarms were never set doesn't ask for one. **Not now** hides the check until the next alarm rings or the app is opened again. A check left open closes when its hour of late check-in is over, and a solved one makes room for the next.
- The sleep goal is saved under its own key, separate from the plan, so plans saved by older versions still load. Changing it never reschedules alarms. `WakeModel.tonight` turns the next morning that hasn't rung yet into a `SleepNight`: before **Go to bed by** you can wind down, until **Latest bedtime** you can still get your minimum, and after that you're below it.

### The lock-screen banner

One night has three phases, each with its own look:

```
banner appears       ideal bedtime         latest bedtime          first alarm
(bedtime − 1 h)      (alarm − ideal)       (alarm − minimum)
────┬───────────────────┬─────────────────────┬───────────────────────┬────
    │ WIND DOWN          │ SLEEP NOW           │ BELOW MINIMUM         │ banner ends
    │ countdown to bed   │ countdown to alarm  │ orange, two buttons   │
```

- `SleepBanner.refresh` (through `WakeModel.refreshBanner`) keeps one Live Activity for the upcoming night. When the app is opened during the day, it asks iOS to **schedule** the banner for the evening (`Activity.request(…, start:)`), so it appears even if the app isn't opened again. It runs on launch, when the app leaves the screen, after every alarm sync and move, and when the goal or banner settings change. Stopping an alarm runs it too (`AlarmStoppedIntent`), which ends last night's banner and asks for tonight's even if the app stays closed. That one is best effort: iOS only promises to run it on an unlocked phone.
- The banner works out its phase whenever it's drawn. It's redrawn on every update, and on its own at its *stale date*, which is set to the next phase change. So the change to **Sleep now** needs no app. The change to **Below minimum** comes from the notification (always on time, with the same buttons, and set for every planned night, not just the next), a background refresh (best effort: iOS decides when, and never in the Simulator) and, while the app runs, a timer.
- The buttons run `MoveAlarmIntent` in the app's process without opening it. A move is stored in `WakeModel.shifts` (morning id → minutes, own storage key). `WakePlan.mornings(…shifts:)` applies it to that morning's whole window, so the usual sync cancels the old alarms and schedules the moved ones. **Sleep 6 h** sets the first alarm to now + your minimum, rounded up to 5 minutes. Moves add up, are capped at 3 h after the planned time and stay before the next morning. A move is dropped once its morning is over, or when you pick another wake-up time.
- A button from an older banner or notification (another morning) does nothing. The banner ends when the morning's alarm rings or you check in.
- iOS keeps a Live Activity active for at most **8 hours**, then shows its last state for up to **4 more hours**. With an 8 h ideal and a 1 h lead the banner runs about 9 hours, so its final hour shows in that ended state. Swiping the banner away hides it for that night.

## Design

The app looks like iOS 15, in the style of the Health app: a grouped gray background, rounded cards with a colored symbol and title, big rounded numbers, a large title with today's date over it, and a tab bar along the bottom. It follows the system's light or dark mode. Each part of the app has a color: alarms orange (also the accent), sleep indigo, history green, warnings red.

On iOS 26 and later, the system's own tab bar, navigation bar, toolbars, forms and lists, switches, segmented controls and prominent buttons all turn into Liquid Glass. So the app doesn't use them. `Design/DesignSystem.swift` draws the classic versions from plain shapes and system colors instead:

- `TabPage`: a scrolling page whose large title gives way to a small title bar once it scrolls away, like iOS 15's navigation bar.
- `Card`, `CardHeader`, `SectionHeader`, `CardFooter`: the Health-style cards, and the gray captions above and below them.
- `FilledButtonStyle` and `TintedButtonStyle`: the 50 pt rounded buttons.
- `ClassicToggleStyle`, `ClassicSegmentedControl`, `StepperControl`, `ChipButton`: the iOS 15 switch (green, with a white knob), segmented control (raised white pill), stepper (− | +) and capsule choices. VoiceOver reads them like the system controls, and every one takes taps over at least 44 pt.
- The tab bar (`Views/RootView.swift`) is a blurred material with a hairline on top. Tapping the open tab scrolls its page to the top.
- Sheets are full height with an opaque background: shorter sheets float inset from the screen edges on iOS 26+. Their buttons sit in the sheet itself, not in a toolbar. The time pickers are classic wheels.

The system keyboard and the Lock Screen keep the current iOS look; an app can't change those.

## Known limits and next steps

- If the app isn't opened for 3+ days, the scheduled mornings run out. The banner's background refresh tops them up whenever iOS runs it, but that's best effort and only happens while the banner is on.
- Mornings more than 23 hours ahead keep the time zone they were set in until the app opens again, or iOS runs it in the background. The same goes for alarms that a long flight west (Sydney to Los Angeles) would make ring a day early: open the app after landing.
- The banner's change to **Below minimum** relies on the notification, the background refresh or the app running. If notifications are off and iOS skips the refresh, the banner may still show **Sleep now** until the app runs again, for example when you open it.
- Alarms use the system sound. AlarmKit can play custom `.caf` sounds (`sound: .named("…")`), for example a gentler sound early in the window and a harsher one at the deadline.
- "Smart" wake-up based on your sleep phase isn't possible from the iPhone alone. It would need an Apple Watch app that reads motion and heart rate during the night.
- The finger-counting thresholds (`FingerCounter`'s `static let`s) were set from hand geometry, not tuned on many hands. A thumb held tight against the index finger is the most likely misread. Use the debug finger row to tune them.
- Hand detection gets worse in very low light. Full screen brightness helps, but a pitch-dark room can still fail; that's what **Keypad if the camera fails** is for.
- Ideas: a harder check (walk to a spot, scan a barcode in the bathroom), a share-your-streak accountability buddy.
