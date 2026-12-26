# Live Activity relay

iOS may refuse `Activity.update` from an app that is kept running only by background audio
([Apple forums 748569](https://developer.apple.com/forums/thread/748569)), so Sitwell sends
posture changes here and this Worker sends them back to the same iPhone as
[ActivityKit push notifications](https://developer.apple.com/documentation/activitykit/starting-and-updating-live-activities-with-activitykit-push-notifications).

**Not deployed yet.** With no relay URL in the app build, the feature is off.

## Request

`POST /v1/live-activity`, `Content-Type: application/json`, at most 1 KB, exactly these fields:

| Field | Allowed |
| --- | --- |
| `token` | lowercase hex, 64 to 400 characters |
| `environment` | `sandbox`, `production` |
| `event` | `update`, `end` |
| `priority` | `10` (posture or companion changed), `5` (renewal) |
| `timestamp` | Unix seconds, within 15 minutes of now |
| `state.posture` | `calibrating`, `upright`, `slouching`, `paused`, `backgroundOff`, `needsSetup`, `inBackground` |
| `state.goodMinutes` | 0 to 1440 |
| `state.species` | `turtle`, `otter`, `fox` |
| `state.updatedAt`, `state.validUntil` | Unix seconds; `validUntil` at most 15 minutes after `updatedAt` |

The Worker builds the APNs payload itself and converts the two state dates to seconds since
2001, which is what ActivityKit's `JSONDecoder` reads. `test/fixtures/` holds its output; the
app's tests decode the same files.

| Answer | Meaning |
| --- | --- |
| 200 | APNs accepted it (not proof that the phone showed it) |
| 400, 405, 413, 415 | Bad request |
| 410 `token_gone` | APNs 410: stop using the token |
| 422 `bad_device_token` | APNs 400 `BadDeviceToken` / `DeviceTokenNotForTopic` (often the wrong environment) |
| 429 | Rate limit, here or at APNs |
| 502 | APNs error or unreachable |
| 503 | Secrets missing or rejected by APNs |

## Test

    npm test

Keys used by the tests are generated on each run.

## Deploy (owner only)

Needs Wrangler 4.36 or later and an APNs authentication key (`.p8`) for team `H22793ZXM6`.
Never commit the key; `.p8` and `.dev.vars` are git-ignored.

    wrangler secret put APNS_KEY_P8 < /path/to/AuthKey_XXXXXXXXXX.p8
    wrangler secret put APNS_KEY_ID
    wrangler secret put APNS_TEAM_ID
    wrangler deploy

If the key is limited to one APNs environment, add `APNS_SANDBOX_KEY_P8` and
`APNS_SANDBOX_KEY_ID` for Debug builds.

**Check right after deploying** that the Worker reaches APNs, using a made-up token:

    now=$(date +%s)
    curl -i https://<worker-host>/v1/live-activity -H 'content-type: application/json' \
      -d '{"token":"'$(printf 'ab%.0s' {1..40})'","environment":"production","event":"update","priority":5,"timestamp":'$now',"state":{"posture":"upright","goodMinutes":0,"species":"turtle","updatedAt":'$now',"validUntil":'$((now+600))'}}'

`422 bad_device_token` means APNs answered, so HTTP/2 and the key work. `502 apns_unreachable`
means the Worker could not talk to APNs; `503` means the secrets are wrong.

APNs accepts only HTTP/2. Cloudflare documents no HTTP version for a Worker's `fetch`. A
Cloudflare engineer wrote that production upgrades to HTTP/2 while local `workerd` cannot
([workerd#4841](https://github.com/cloudflare/workerd/issues/4841), August 2025); one user in
the same issue reported a rejected fetch from a deployed Worker in December 2026. So
`wrangler dev` cannot reach APNs, and the check above is the first real proof. If it fails,
`src/relay.js` can run on any host whose HTTP client speaks HTTP/2 by passing its own `send`
to `createRelay`.

## Abuse

The address is public (this repository and the app). There are no accounts and nothing to steal.

- A push needs a valid activity token, which is long, random, per activity and only on that
  iPhone and in transit. Without one, a caller can only collect errors.
- With someone's token, a caller could only change posture word, minutes and companion on
  that one card, or end it. No text or alert can be sent.
- Junk requests use up the Worker's request quota, and many bad tokens can make APNs slow or
  drop the connection. Either way cards fall back to "Tracking in background"; the app works.
- In place: strict validation, small body, fixed topic and hosts, limits per address (300/min)
  and per hashed token (12/min). Cloudflare's limits are approximate and per location.
- Possible later: [App Attest](https://developer.apple.com/documentation/devicecheck/establishing-your-app-s-integrity),
  so only genuine copies of the app are accepted. It needs a stored public key and counter per
  install, which ends the stateless design. A shared secret in the app would not help: it can
  be read out of the binary.

## Privacy

The Worker stores nothing and writes no logs. Keep `observability` off and do not add Logpush
or `console.log`: the APNs URL contains the token. Cloudflare and Apple process the request,
including the IP address, under their own terms.
