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

## How long the "Tracking in background" card lasts

The update sent while leaving may be the last one iOS accepts, so it carries a deadline two
hours ahead and a timer the system counts by itself (`neutralStaleInterval`).

| What happens | What the card shows |
|---|---|
| Tracking goes on | "Tracking in background" with the running timer, up to 2 hours after the last accepted update |
| Longer than 2 hours without opening Sitwell | "Posture not shown", no timer, although tracking may continue |
| Headphones disconnect, or a call or other app stops the sound | The audio has stopped, so iOS should accept "Waiting for AirPods" or "Tracking paused" |
| The session ends while the sound still plays (motion stops, route stays) | The sound is stopped first, then the card is updated or ended |
| Sitwell is quit from the app switcher | Ended before the process exits |
| iOS kills Sitwell, or it crashes | "Tracking in background" until the 2 hours run out |
| After a disconnect, AirPods stay out | "Waiting for AirPods" until Sitwell is opened |
| Sitwell is opened or launched again | Corrected, or ended if no session is open |

## Confirm it on the phone (works with the App Store build)

1. Connect the iPhone to a Mac by cable and open Console. Select the iPhone.
2. In the Action menu turn on Include Info Messages and Include Debug Messages. Press Start
   and search for `update activity`.
3. In Sitwell, wear the AirPods, turn Focus Sound on and start a session.
4. Go to the Home Screen for one minute, then lock the phone for one minute.
5. Save the lines. "only playing background media so is forbidden" confirms the rule.

For Sitwell's own log, install TestFlight 1.0.9 (52) and start a session with AirPods and
Focus Sound on:

1. Go to the Home Screen and stay there for one minute, leaning forward now and then.
2. Lock the phone for 12 minutes. The card should still read "Tracking in background" with
   the timer running.
3. Take a short call.
4. Take both AirPods out for a few seconds and put them back, then open Sitwell. The Focus
   Sound should be playing again.
5. Quit Sitwell from the app switcher. The card should go away.
6. Open Sitwell, tap the Focus Sound card and choose Copy diagnostic log, then paste it into
   a note. Do this straight away: the log keeps only the latest 1,000 lines.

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
