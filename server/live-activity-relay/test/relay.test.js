import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRelay, buildPayload, invalidField, MAX_BODY_BYTES, TOPIC } from '../src/relay.js'

const NOW = 1_800_000_000
const TOKEN = 'ab'.repeat(80)

// A throwaway key made for this run: no real APNs material is ever in the repo.
const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])
const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', pair.privateKey)).toString('base64')
const KEY_P8 = `-----BEGIN PRIVATE KEY-----\n${pkcs8}\n-----END PRIVATE KEY-----\n`
const ENV = { APNS_KEY_P8: KEY_P8, APNS_KEY_ID: 'TESTKEY123', APNS_TEAM_ID: 'TESTTEAM12' }

const body = (changes = {}, state = {}) => ({
  token: TOKEN, environment: 'production', event: 'update', priority: 10, timestamp: NOW,
  state: { posture: 'slouching', goodMinutes: 7, species: 'fox', updatedAt: NOW, validUntil: NOW + 600, ...state },
  ...changes,
})

const post = (payload, headers = {}) => new Request('https://relay.example/v1/live-activity', {
  method: 'POST',
  headers: { 'content-type': 'application/json', 'cf-connecting-ip': '192.0.2.1', ...headers },
  body: typeof payload === 'string' ? payload : JSON.stringify(payload),
})

function relay({ status = 200, reason, throws, clock = () => NOW } = {}) {
  const sent = []
  const handle = createRelay({
    now: clock,
    send: async (url, init) => {
      sent.push({ url, init })
      if (throws) throw new Error(`failed ${url}`)
      return new Response(reason ? JSON.stringify({ reason }) : null, { status })
    },
  })
  return { handle, sent }
}

const decode = part => JSON.parse(Buffer.from(part, 'base64url'))

test('sends the headers APNs needs to the host of the environment', async () => {
  for (const [environment, host] of [['production', 'api.push.apple.com'], ['sandbox', 'api.sandbox.push.apple.com']]) {
    const { handle, sent } = relay()
    assert.equal((await handle(post(body({ environment })), ENV)).status, 200)
    assert.equal(sent[0].url, `https://${host}/3/device/${TOKEN}`)
    const headers = sent[0].init.headers
    assert.equal(headers['apns-push-type'], 'liveactivity')
    assert.equal(headers['apns-topic'], TOPIC)
    assert.equal(TOPIC, 'ee.diem.sitwell.push-type.liveactivity')
    assert.equal(headers['apns-priority'], '10')
    assert.equal(headers['apns-expiration'], String(NOW + 600))
  }
})

test('signs an ES256 provider token that verifies', async () => {
  const { handle, sent } = relay()
  await handle(post(body()), ENV)
  const [header, claims, signature] = sent[0].init.headers.authorization.replace('bearer ', '').split('.')
  assert.deepEqual(decode(header), { alg: 'ES256', kid: 'TESTKEY123' })
  assert.deepEqual(decode(claims), { iss: 'TESTTEAM12', iat: NOW })
  assert.equal(Buffer.from(signature, 'base64url').length, 64)
  assert.ok(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, pair.publicKey,
    Buffer.from(signature, 'base64url'), new TextEncoder().encode(`${header}.${claims}`)))
})

test('reuses the provider token for 40 minutes, then signs a new one', async () => {
  let time = NOW
  const { handle, sent } = relay({ clock: () => time })
  for (const offset of [0, 1500, 2399, 2400]) {
    time = NOW + offset
    await handle(post(body({ timestamp: time }, { updatedAt: time, validUntil: time + 600 })), ENV)
  }
  const tokens = sent.map(s => s.init.headers.authorization)
  assert.equal(new Set(tokens.slice(0, 3)).size, 1)
  assert.notEqual(tokens[3], tokens[0])
})

test('a sandbox key of its own is used when set', async () => {
  const { handle, sent } = relay()
  await handle(post(body({ environment: 'sandbox' })),
    { ...ENV, APNS_SANDBOX_KEY_P8: KEY_P8, APNS_SANDBOX_KEY_ID: 'SANDBOX123' })
  assert.equal(decode(sent[0].init.headers.authorization.split(' ')[1].split('.')[0]).kid, 'SANDBOX123')
})

// The app's test suite decodes these same files into ContentState.
test('builds the payload the app decodes', () => {
  for (const [name, input] of [['update', body()], ['end', body({ event: 'end' }, { posture: 'paused' })]]) {
    const fixture = JSON.parse(readFileSync(new URL(`fixtures/${name}-payload.json`, import.meta.url)))
    assert.deepEqual(buildPayload(input), fixture)
  }
})

test('rejects anything that is not exactly the expected request', () => {
  const cases = [
    [body({ token: 'AB'.repeat(80) }), 'token'], [body({ token: 'abc' }), 'token'],
    [body({ token: 'ab'.repeat(201) }), 'token'], [body({ token: `${'ab'.repeat(40)}/../x` }), 'token'],
    [body({ environment: 'toString' }), 'environment'], [body({ event: 'start' }), 'event'],
    [body({ priority: 1 }), 'priority'], [body({ timestamp: NOW - 3600 }), 'timestamp'],
    [body({ timestamp: NOW + 0.5 }), 'timestamp'], [body({ alert: 'hi' }), 'body'],
    [body({}, { name: 'x' }), 'state'], [body({}, { posture: 'Sit up now' }), 'posture'],
    [body({}, { species: 'cat' }), 'species'], [body({}, { goodMinutes: -1 }), 'goodMinutes'],
    [body({}, { goodMinutes: 1441 }), 'goodMinutes'], [body({}, { validUntil: NOW + 3600 }), 'validUntil'],
    [body({}, { validUntil: NOW - 1 }), 'validUntil'], [null, 'body'], [[], 'body'],
  ]
  for (const [input, field] of cases) assert.equal(invalidField(input, NOW), field, field)
  assert.equal(invalidField(body(), NOW), null)
})

test('refuses bad requests before contacting APNs', async () => {
  const { handle, sent } = relay()
  const status = async request => (await handle(request, ENV)).status
  assert.equal(await status(new Request('https://relay.example/v1/live-activity')), 405)
  assert.equal(await status(new Request('https://relay.example/', { method: 'POST' })), 404)
  assert.equal(await status(post(body(), { 'content-type': 'text/plain' })), 415)
  assert.equal(await status(post('{')), 400)
  assert.equal(await status(post(body({ event: 'start' }))), 400)
  assert.equal(await status(post('x'.repeat(MAX_BODY_BYTES + 1))), 413)
  assert.equal(sent.length, 0)
})

test('limits by address and by a hash of the token', async () => {
  const keys = []
  const limiter = success => ({ limit: async ({ key }) => (keys.push(key), { success }) })
  const { handle, sent } = relay()
  for (const env of [{ IP_LIMIT: limiter(false) }, { TOKEN_LIMIT: limiter(false) }]) {
    const response = await handle(post(body()), { ...ENV, ...env })
    assert.equal(response.status, 429)
    assert.equal(response.headers.get('retry-after'), '60')
  }
  assert.equal(keys[0], '192.0.2.1')
  assert.ok(!keys[1].includes(TOKEN))
  assert.equal(sent.length, 0)
})

test('maps APNs answers to clear ones', async () => {
  const cases = [
    [400, 'BadDeviceToken', 422, 'bad_device_token'],
    [400, 'BadPriority', 502, 'apns_error'],
    [403, 'InvalidProviderToken', 503, 'relay_credentials'],
    [410, 'Unregistered', 410, 'token_gone'],
    [429, 'TooManyRequests', 429, 'rate_limited'],
    [500, 'InternalServerError', 502, 'apns_error'],
  ]
  for (const [status, reason, expected, error] of cases) {
    const response = await relay({ status, reason }).handle(post(body()), ENV)
    assert.equal(response.status, expected, reason)
    assert.deepEqual(await response.json(), { error })
  }
})

test('says so when APNs is unreachable or secrets are missing, without echoing the token', async () => {
  const unreachable = await relay({ throws: true }).handle(post(body()), ENV)
  assert.equal(unreachable.status, 502)
  assert.ok(!(await unreachable.text()).includes(TOKEN))
  assert.equal((await relay().handle(post(body()), {})).status, 503)
})

test('logs nothing', () => {
  for (const file of ['relay.js', 'index.js']) {
    assert.ok(!readFileSync(new URL(`../src/${file}`, import.meta.url), 'utf8').includes('console.'))
  }
})
