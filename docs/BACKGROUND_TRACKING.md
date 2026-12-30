# Background tracking, Lock Screen and Dynamic Island

Investigated 30 December 2026 against 1.0.8 (51). Nothing here was run on a physical device.

## Can the card change colour off screen without a server?

No, not while Focus Sound is the only thing keeping the app running.

- The iOS 26.4 simulator runtime's Live Activity code (`SessionCore.framework`) logs
  "Process is only playing background media so is forbidden to update activity", and
  "Process is doing more than playing background media so is permitted to update activity".
  The exception needs the Apple-private entitlement
  `com.apple.private.sessionkit.backgroundAudioUpdater`.
- A 2022 Console log from an iPhone 14 Pro shows the same refusal
  (<https://shadowfacts.net/2022/live-activities/>).
- Apple's ActivityKit documentation says background updates are allowed and does not
  mention the rule.
- The simulator always judged Sitwell "doing more than playing background media", so
  updates succeed there. The refusal has to be confirmed on a phone (below).
- Not the cause: the update budget and `NSSupportsLiveActivitiesFrequentUpdates` (both
  concern pushes), content size, or Sitwell skipping updates.

Live colour off screen therefore needs the push relay.

## Confirm it on the phone (works with the App Store build)

1. Connect the iPhone to a Mac by cable and open Console. Select the iPhone.
2. In the Action menu turn on Include Info Messages and Include Debug Messages. Press Start
   and search for `update activity`.
3. In Sitwell, wear the AirPods, turn Focus Sound on and start a session.
4. Go to the Home Screen for one minute, then lock the phone for one minute.
5. Save the lines. "only playing background media so is forbidden" confirms the rule.

For Sitwell's own log, install a TestFlight build of this branch (the log is off in App
Store builds), repeat steps 3 and 4, then also leave it locked for 12 minutes, take one
call, and take one AirPod out and put it back. Open Sitwell, tap the Focus Sound card and
choose Copy diagnostic log.

## Fixed on this branch

- After the headphones dropped, even briefly, Focus Sound never restarted, so background
  tracking was silently off for the rest of the session (`FocusSoundEngine`,
  `handleRouteChange`). It now restarts when the same headphones return.
- An interruption that never sent "ended" left the sound off even after reopening the app
  (`AppStore.startWantedSound` skips while interrupted).
- The diagnostic log now records Live Activity requests and their failures, audio
  interruptions and output changes, lock and unlock, suspension gaps and sample age.

Verified by unit tests with posted audio notifications, not with real headphones.

## Open, from reading the code (not verified on a device)

Lock Screen and Dynamic Island:

- If renewals are refused, the neutral card expires 10 minutes after leaving: "Posture not
  shown", and the session timer stops, while tracking continues
  (`PostureLiveActivity.content`, `SitwellWidgets` `expired`). A longer deadline avoids
  that but leaves "Tracking in background" up longer if iOS kills the app. Owner's choice.
- After a call, the card may stay on "Tracking paused" while tracking has resumed, because
  the correction is sent while audio plays again (`PostureLiveActivity.update`).
- A card cannot be started, or restarted after being swiped away, off screen.
- Off screen with no relay, every posture flip resends the same neutral card. Harmless.

Tracking:

- A call, or a headphone drop, stops the audio; iOS then suspends the app, and it may not
  run again until opened (`AppStore.syncMeasuring`). The 10 second disconnect grace
  therefore does not help off screen.
- "Posture session ended" can arrive late: the 10 second wait only runs while the app does,
  and restarts after a suspension (`AppStore.tickGame`).
