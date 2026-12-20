# Wake Window

An iPhone alarm for people who struggle to get up.

A single alarm is easy to sleep through or turn off half-asleep. Wake Window gives you a **wake window** instead. You choose when the alarms start and the time you must be out of bed, and the phone keeps ringing until you prove you're awake.

```
 07:00                                                   07:30
   ●───────●───────●───────●───────●───────●───────●───────◉
 start waking         rings every few minutes             up by
```

## What it's meant to do

- **Ring across a window, not once.** You set *Start waking* (for example 07:00) and *Up by* (for example 07:30). Between those times the phone rings every few minutes, and one last alarm rings at the deadline.
- **Make waking up deliberate.** Stopping one alarm silences only that one. To cancel the rest of the morning, you open the app (the *I'm up* button on any alarm does that) and solve three quick math problems.
- **Keep you accountable.** Each check-in is logged as on time or late, and the app keeps an on-time streak.
- **Plan your sleep backwards from the alarm.** You set an ideal amount of sleep and a minimum (8 h and 6 h by default). The app works out when to go to bed for each, counting up to your first alarm.
- **Warn you at bedtime.** In the evening, a Lock Screen banner counts down to bedtime, then to the first alarm. If falling asleep right now would still leave you under your minimum, it turns orange. It then offers to move that morning's alarms later (*Sleep 6 h* or *+30 min*).
- **Move one morning without changing the plan.** You can shift the next morning's whole window by up to 3 hours. Your regular schedule stays the same.

## Built with

A native iOS app in SwiftUI, built on **AlarmKit** (iOS 26). AlarmKit is Apple's framework for real system alarms in third-party apps. These alarms ring even when the phone is on silent or in a Focus mode, and they show on the Lock Screen like the built-in Clock alarms. The bedtime banner is a Live Activity.

## Status

Early and in active development. I'm testing it on my own iPhone. The code lives on the `alpha` branch and the feature branches stacked on it. For now, `main` holds only this overview.
