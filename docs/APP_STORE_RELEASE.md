# Sitwell — App Store release checklist

## Build identity

- App target: `ee.diem.sitwell`
- Widget target: `ee.diem.sitwell.Widgets`
- Minimum iOS: 17.0
- Current release version/build: 1.0.1 (15)
- Increment the build number for every TestFlight/App Store upload.

## Required before TestFlight

- Confirm the existing Motion usage description appears in the release archive:
  `Sitwell reads your AirPods' head motion to notice slouching... Motion data never leaves your iPhone.`
- Set the final 1024×1024 App Store icon (no transparency, no rounded-corner mask baked in).
- Test on a real compatible AirPods/Beats device: connect → greeting; disconnect → stroll → sleep;
  posture progression; foreground → background session pause → foreground resume;
  notification permission path; widget.
- Archive with an Apple Distribution certificate and validate in Xcode Organizer.

## App Store Connect metadata draft

- Name: **Sitwell: Posture Companion**
- Subtitle: **A gentle nudge to sit tall**
- Promotional text: **Your companion mirrors your posture and gives a gentle nudge when you start to slouch.**
- Description: **Sitwell turns compatible headphone motion into a posture companion. Your character follows along as you lean forward, celebrates when you straighten up, and can remind you to reset during the day. Motion is processed on your iPhone to provide the experience. Optionally, connect with friends to share status and send gentle nudges.**
- Keywords: `posture,neck,slouch,ergonomics,focus,wellness,airpods,habit`
- Support URL: `https://sitwell-support.maple-beech-1471.chatgpt.site/support`
- Privacy-policy URL: `https://sitwell-support.maple-beech-1471.chatgpt.site/privacy`
- Terms URL: `https://sitwell-support.maple-beech-1471.chatgpt.site/terms`

## Privacy labels

The app stores settings and posture summaries locally with `UserDefaults`, uses Core Motion,
and has an optional CloudKit social layer for friend codes, display names, status sharing, and
nudges. The privacy policy and App Store privacy questionnaire must disclose CloudKit-backed
social data accurately. Do not claim health diagnosis or treatment; position it as a
wellness/habit companion.

The Friends safety update intentionally reuses the deployed `Nudge` record schema for
blocks and reports, with kinds that do not match notification subscriptions. It adds no
new CloudKit record types, fields, or query indexes. Still confirm the existing Production
schema and indexes before submission.

## Store assets

- iPhone screenshots: 6.7-inch and 6.1-inch (Home upright, gentle slouch, recovery stretch,
  Friends/summary, Settings, headphone connection state).
- Optional preview video: 15–30 seconds, portrait, showing connect → greeting → posture → stretch.
- App Review notes: compatible with AirPods Pro, AirPods (3rd gen or newer), AirPods Max,
  and Beats Fit Pro; motion is unavailable in Simulator.
