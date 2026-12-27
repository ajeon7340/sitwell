// Sitwell Live Activity relay. Stateless: it checks one request, builds the APNs payload
// itself, signs a provider token and forwards. It stores and logs nothing.

export const POSTURES = ['calibrating', 'upright', 'slouching', 'paused', 'backgroundOff', 'needsSetup', 'inBackground']
export const SPECIES = ['turtle', 'otter', 'fox']
export const TOPIC = 'ee.diem.sitwell.push-type.liveactivity'
export const MAX_BODY_BYTES = 1024

const HOSTS = { production: 'https://api.push.apple.com', sandbox: 'https://api.sandbox.push.apple.com' }
// Swift's default JSONDecoder reads a Date as seconds since 2001-01-01, and ActivityKit
// decodes content-state with exactly that.
const REFERENCE_DATE = 978307200
const CLOCK_SKEW = 900
const MAX_VALIDITY = 900
// APNs wants a provider token renewed no sooner than 20 and no later than 60 minutes.
const JWT_LIFETIME = 40 * 60
const APNS_TIMEOUT_MS = 4000

const isInt = (value, min, max) => Number.isInteger(value) && value >= min && value <= max
const hasExactly = (object, keys) =>
  typeof object === 'object' && object !== null && !Array.isArray(object)
  && Object.keys(object).length === keys.length && keys.every(key => Object.hasOwn(object, key))

/** Returns the name of the first bad field, or null. */
export function invalidField(body, now) {
  if (!hasExactly(body, ['token', 'environment', 'event', 'priority', 'timestamp', 'state'])) return 'body'
  if (typeof body.token !== 'string' || !/^(?:[0-9a-f]{2}){32,200}$/.test(body.token)) return 'token'
  if (!Object.hasOwn(HOSTS, body.environment) || typeof body.environment !== 'string') return 'environment'
  if (body.event !== 'update' && body.event !== 'end') return 'event'
  if (body.priority !== 5 && body.priority !== 10) return 'priority'
  if (!isInt(body.timestamp, now - CLOCK_SKEW, now + CLOCK_SKEW)) return 'timestamp'
  const state = body.state
  if (!hasExactly(state, ['posture', 'goodMinutes', 'species', 'updatedAt', 'validUntil'])) return 'state'
  if (!POSTURES.includes(state.posture)) return 'posture'
  if (!isInt(state.goodMinutes, 0, 1440)) return 'goodMinutes'
  if (!SPECIES.includes(state.species)) return 'species'
  if (!isInt(state.updatedAt, now - CLOCK_SKEW, now + CLOCK_SKEW)) return 'updatedAt'
  if (!isInt(state.validUntil, state.updatedAt, state.updatedAt + MAX_VALIDITY)) return 'validUntil'
  return null
}

/** Only fields built here reach APNs: no text from the request is ever forwarded. */
export function buildPayload({ event, timestamp, state }) {
  const aps = {
    timestamp,
    event,
    'content-state': {
      posture: state.posture,
      goodMinutes: state.goodMinutes,
      species: state.species,
      updatedAt: state.updatedAt - REFERENCE_DATE,
      validUntil: state.validUntil - REFERENCE_DATE,
    },
  }
  if (event === 'end') aps['dismissal-date'] = timestamp - 1 // past: remove at once
  else aps['stale-date'] = state.validUntil
  return { aps }
}

export function apnsRequest(body, jwt) {
  return {
    url: `${HOSTS[body.environment]}/3/device/${body.token}`,
    init: {
      method: 'POST',
      headers: {
        authorization: `bearer ${jwt}`,
        'apns-push-type': 'liveactivity',
        'apns-topic': TOPIC,
        'apns-priority': String(body.priority),
        // Worthless once the card would be stale anyway. An end is kept a little longer.
        'apns-expiration': String(body.event === 'end' ? body.timestamp + 600 : body.state.validUntil),
        'content-type': 'application/json',
      },
      body: JSON.stringify(buildPayload(body)),
    },
  }
}

const base64url = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes)))
  .replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '')
const encodeJSON = object => base64url(new TextEncoder().encode(JSON.stringify(object)))

export async function signJWT({ keyP8, keyId, teamId }, issuedAt) {
  const der = Uint8Array.from(atob(keyP8.replace(/-----[^-]+-----|\s/g, '')), c => c.charCodeAt(0))
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign'])
  const unsigned = `${encodeJSON({ alg: 'ES256', kid: keyId })}.${encodeJSON({ iss: teamId, iat: issuedAt })}`
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key,
    new TextEncoder().encode(unsigned))
  return `${unsigned}.${base64url(signature)}`
}

/** One team key for both hosts, or a separate sandbox key if one is set. */
function credentials(env, environment) {
  const sandbox = environment === 'sandbox' && env.APNS_SANDBOX_KEY_P8
  const keyP8 = sandbox ? env.APNS_SANDBOX_KEY_P8 : env.APNS_KEY_P8
  const keyId = sandbox ? env.APNS_SANDBOX_KEY_ID : env.APNS_KEY_ID
  return keyP8 && keyId && env.APNS_TEAM_ID ? { keyP8, keyId, teamId: env.APNS_TEAM_ID } : null
}

const answer = (status, error, headers = {}) => new Response(
  error ? JSON.stringify({ error }) : '{}',
  { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store', ...headers } })

async function mapAPNs(response) {
  if (response.ok) return answer(200)
  const reason = await response.json().then(json => String(json.reason), () => '')
  if (response.status === 410) return answer(410, 'token_gone')
  if (response.status === 429) return answer(429, 'rate_limited', { 'retry-after': '120' })
  if (response.status === 400 && (reason === 'BadDeviceToken' || reason === 'DeviceTokenNotForTopic')) {
    return answer(422, 'bad_device_token')
  }
  if (response.status === 403) return answer(503, 'relay_credentials')
  return answer(502, 'apns_error')
}

async function readBody(request) {
  if (Number(request.headers.get('content-length') ?? 0) > MAX_BODY_BYTES) return null
  const chunks = []
  let size = 0
  for await (const chunk of request.body ?? []) {
    size += chunk.byteLength
    if (size > MAX_BODY_BYTES) return null
    chunks.push(chunk)
  }
  return new Blob(chunks).text()
}

async function allowed(limiter, key) {
  return limiter ? (await limiter.limit({ key })).success : true
}

/** `now` is in seconds; `send` is fetch. Both are replaced in tests. */
export function createRelay({ send = (url, init) => fetch(url, init), now = () => Math.floor(Date.now() / 1000) } = {}) {
  const tokens = new Map() // key id -> { jwt, issuedAt }: provider tokens only

  async function providerToken(creds) {
    const current = now()
    const cached = tokens.get(creds.keyId)
    if (cached && current - cached.issuedAt < JWT_LIFETIME) return cached.jwt
    const jwt = await signJWT(creds, current)
    tokens.set(creds.keyId, { jwt, issuedAt: current })
    return jwt
  }

  return async function handle(request, env) {
    if (new URL(request.url).pathname !== '/v1/live-activity') return answer(404, 'not_found')
    if (request.method !== 'POST') return answer(405, 'method_not_allowed', { allow: 'POST' })
    if (!request.headers.get('content-type')?.startsWith('application/json')) return answer(415, 'content_type')
    const ip = request.headers.get('cf-connecting-ip') ?? 'unknown'
    if (!await allowed(env.IP_LIMIT, ip)) return answer(429, 'rate_limited', { 'retry-after': '60' })

    const text = await readBody(request)
    if (text === null) return answer(413, 'too_large')
    let body
    try { body = JSON.parse(text) } catch { return answer(400, 'json') }
    const bad = invalidField(body, now())
    if (bad) return answer(400, `invalid_${bad}`)

    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(body.token))
    if (!await allowed(env.TOKEN_LIMIT, base64url(digest))) {
      return answer(429, 'rate_limited', { 'retry-after': '60' })
    }

    const creds = credentials(env, body.environment)
    if (!creds) return answer(503, 'relay_not_configured')
    try {
      const { url, init } = apnsRequest(body, await providerToken(creds))
      const response = await send(url, { ...init, redirect: 'manual', signal: AbortSignal.timeout(APNS_TIMEOUT_MS) })
      if (response.status === 403) tokens.delete(creds.keyId)
      return await mapAPNs(response)
    } catch {
      // Deliberately silent: an error could carry the URL, which holds the token.
      return answer(502, 'apns_unreachable')
    }
  }
}
