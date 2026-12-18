# Wake Window: an alarm for people who struggle to get up

You set two times:

- **Start waking me at**: when the first alarm rings (for example 07:00)
- **I must be up by**: your deadline (for example 07:30)

Between them, the phone rings every few minutes. The alarms get more urgent as the deadline gets closer, and one last alarm rings at the deadline itself. Tapping **Stop** on a single alarm silences only that one. To cancel the rest of the morning, you open the app (the **I'm up** button on the alarm does that) and solve three quick math problems. Each check-in is logged as on time or late, and the app keeps an on-time streak.

**Sleep goals.** You also set how much sleep you want (**Ideal sleep**, 8 h by default) and the least you can live with (**At least**, 6 h). The app works out when to go to bed for each: **Go to bed by** and **Latest bedtime**. Sleep is counted up to your first alarm, not your deadline, because the first alarm is what wakes you.

The app uses **AlarmKit** (iOS 26), Apple's framework for real alarms in third-party apps. These alarms ring even when the phone is on silent or in a Focus mode, and they show on the Lock Screen like the built-in Clock alarms.

## Files

| File | What it does |
|---|---|
| `WakeWindowApp.swift` | App entry point. Resyncs the alarms every time the app comes to the foreground |
| `Models.swift` | The plan (times, interval, days), mornings, check-ins, storage |
| `WakeModel.swift` | Turns the plan into AlarmKit alarms, cancels them after a check-in |
| `ImUpIntent.swift` | The "I'm up" button on a ringing alarm, which opens the app |
| `SleepGoal.swift` | Sleep goal (ideal and minimum hours) and one night's bedtimes and phases. Foundation only |
| `ContentView.swift` | Setup screen: time pickers, quick window buttons, timeline preview, sleep goal, days, test button |
| `WakeChallengeView.swift` | The full-screen wake-up check (3 math problems) |

## What you need

- A **Mac** with **Xcode 26 or newer** (free on the Mac App Store)
- An **iPhone on iOS 26.1 or newer**, and a USB cable
- An **Apple ID**. A free one is enough to run the app on your own phone.

## 1. Create the Xcode project

1. In Xcode, choose **File → New → Project → iOS → App**.
2. Product Name: `WakeWindow`. Interface: **SwiftUI**. Language: **Swift**. Storage: **None**.
3. Team: choose your Apple ID. If it isn't listed, add it under **Xcode → Settings → Accounts**. It shows up as "(Personal Team)".
4. Organization Identifier: something unique, for example `com.yourname`.
5. In the project navigator, delete the generated `ContentView.swift` and `WakeWindowApp.swift` (choose **Move to Trash**).
6. Drag the 7 `.swift` files from the `WakeWindow` folder into the project's `WakeWindow` group. Tick **Copy items if needed** and the `WakeWindow` target.

## 2. Two settings that are required

1. **Allow alarms.** Select the project → the **WakeWindow** target → the **Info** tab. Under *Custom iOS Target Properties*, click **+** and add:
   - Key: `NSAlarmKitUsageDescription`
   - Type: String
   - Value: `Wake Window rings alarms between your wake-up time and your deadline.`

   Without this key AlarmKit refuses to schedule anything.
2. **Minimum iOS version.** On the **General** tab, set **Minimum Deployments → iOS** to **26.1** or later.

## 3. Run it on your iPhone

1. Connect the iPhone with the cable. Unlock it and tap **Trust** on the phone.
2. On the iPhone, open **Settings → Privacy & Security → Developer Mode** and turn it on. The phone restarts. The option only appears after the phone has been connected to Xcode once. If you don't see it, do step 3 first and come back.
3. In Xcode's toolbar, pick your iPhone as the run destination and press **⌘R**.
4. The first time, the phone may say the developer is untrusted. Go to **Settings → General → VPN & Device Management**, tap your Apple ID, and choose **Trust**. Then press ⌘R again.
5. When the app asks for permission to schedule alarms, tap **Allow**.

After the first run, you can drop the cable: in **Window → Devices and Simulators**, tick **Connect via network**.

> **Free Apple ID limits:** an app installed this way stops opening after **7 days**. Just press ⌘R again to reinstall it. Your settings are kept. A paid Apple Developer Program membership ($99/year) removes this limit and is needed for TestFlight and the App Store.

## 4. Test plan

Run these on the real phone. The Simulator is fine for the UI, but use the phone to test alarms ringing.

1. **Quick test.** Tap **Test now: 3 alarms, 1 min apart**. Lock the phone and switch it to silent. After 1 minute it should ring with "Good morning…".
2. Tap **Stop**. The next alarm should still ring a minute later. Stopping one alarm doesn't cancel the chain.
3. On the second alarm, tap **I'm up**. The app should open on the math check. Solve it. The third (deadline) alarm should **not** ring.
4. **Late check-in.** Run the test again, stop all 3 alarms, then open the app. The check should appear and log you as late.
5. **Real morning.** Set a window for tomorrow, and check that the top line says "Next: <day> · N alarms". Then try it for real.
6. **Sleep goal.** With the first alarm at 07:00, set **Ideal sleep** to 8 h and **At least** to 6 h. The rows should say **Go to bed by** 23:00 and **Latest bedtime** 01:00. Raise **At least** past 8 h: **Ideal sleep** should follow it up. Lower **Ideal sleep** below **At least**: the minimum should follow it down. Quit and reopen the app: the goal and your alarm settings should both still be there.
7. **Edge cases:** Focus/Do Not Disturb on, the phone locked for hours, the app swiped away from the app switcher, and the phone restarted overnight without being unlocked.

If something doesn't ring, check that alarms are allowed for WakeWindow in **Settings → Apps → WakeWindow**. Then run the app from Xcode and read the red error line in the app, or the Xcode console.

## How it works

- Every time the app opens, `WakeModel.syncAlarms()` keeps the **next 3 mornings** scheduled as fixed-date AlarmKit alarms. It cancels alarms that no longer match your plan and adds the missing ones.
- Each morning is a chain: `start, start + interval, …, deadline` (at most 15 alarms).
- Solving the check calls `completeCheckIn`, which cancels that morning's remaining alarms and saves the check-in.
- The check opens automatically if you open the app from 30 minutes before your first alarm until 1 hour after your deadline. So if you wake up early, you can cancel the chain before it starts.
- The sleep goal is saved under its own key, separate from the plan, so plans saved by older versions still load. Changing it never reschedules alarms. `WakeModel.tonight` turns the next morning that hasn't rung yet into a `SleepNight`: before **Go to bed by** you can wind down, until **Latest bedtime** you can still get your minimum, and after that you're below it.

## Known limits and next steps

- If the app isn't opened for 3+ days, the scheduled mornings run out. The banner's background refresh tops them up whenever iOS runs it, but that's best effort and only happens while the banner is on.
- The banner's change to **Below minimum** relies on the notification, the background refresh or the app running. If notifications are off and iOS skips the refresh, the banner may still show **Sleep now** until the app runs again, for example when you open it.
- Alarms use the system sound. AlarmKit can play custom `.caf` sounds (`sound: .named("…")`), for example a gentler sound early in the window and a harsher one at the deadline.
- "Smart" wake-up based on your sleep phase isn't possible from the iPhone alone. It would need an Apple Watch app that reads motion and heart rate during the night.
- Ideas: a harder check (walk to a spot, scan a barcode in the bathroom), a share-your-streak accountability buddy.
