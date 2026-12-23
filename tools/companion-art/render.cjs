// Run from Sitwell with @napi-rs/canvas 1.2.1. Pass --install to write the catalogs.
// All coordinates are on Turtle's 400 × 360 stage, with the ground at y = 332.
const { createCanvas, Path2D } = require('@napi-rs/canvas')
const fs = require('fs'),
  path = require('path'),
  out = process.env.dest || __dirname
const { sin, cos, PI: pi } = Math
const lerp = (a, b, t) => a + (b - a) * t
const ease = (x) => (x <= 0 ? 0 : x >= 1 ? 1 : x * x * (3 - 2 * x))

// A single soft, seeded wash shared by all poses. Keeping the pattern
// stationary prevents the paper texture from flickering between frames.
const paper = createCanvas(92, 83)
{
  const brush = paper.getContext('2d')
  let seed = 147
  for (let y = 0; y < paper.height; y++) {
    for (let x = 0; x < paper.width; x++) {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
      brush.fillStyle = seed & 0x80000000 ? '#fff6dd' : '#6a421b'
      brush.fillRect(x, y, 1, 1)
    }
  }
}

function render(species, state = 'Idle', n = 0) {
  const fox = species === 'Fox',
    portrait = state === 'Head'
  const canvas = createCanvas(portrait ? 432 : 800, portrait ? 432 : 720)
  const g = canvas.getContext('2d')
  g.scale(2, 2)
  g.lineJoin = g.lineCap = 'round'
  // Match TurtleIdle0's dark umber line, ivory rim and warm cream belly.
  const ink = '#593719',
    eye = '#4f3318',
    rim = '#fff2d9'
  const light = fox ? '#e9a868' : '#c89c71'
  const coat = fox ? '#d78a4e' : '#ad7e54'
  const shade = fox ? '#b46b3e' : '#895c38'
  const paw = '#855733',
    milk = '#f4d9bf'

  function local(x, y, r, draw) {
    g.save()
    g.translate(x, y)
    g.rotate(r)
    draw()
    g.restore()
  }
  function grad(x, y, X, Y, a, b) {
    const p = g.createLinearGradient(x, y, X, Y)
    p.addColorStop(0, a)
    p.addColorStop(1, b)
    return p
  }
  function wash(x, y, radius, center, edge) {
    const p = g.createRadialGradient(x, y, 0, x, y, radius)
    p.addColorStop(0, center)
    p.addColorStop(1, edge)
    return p
  }
  function draw(d, fill, stroke = null, w = 4) {
    const p = typeof d === 'string' ? new Path2D(d) : d
    if (fill) {
      g.fillStyle = fill
      g.fill(p)
    }
    if (stroke) {
      g.lineWidth = w
      g.strokeStyle = stroke
      g.stroke(p)
    }
    return p
  }
  const line = (d, c, w) => draw(d, null, c, w)

  function layer(d, fill, details, edge = ink, w = 4) {
    const p = draw(d, fill)
    g.save()
    g.clip(p)
    details()
    line(p, '#fff1c768', w + 3)
    g.restore()
    line(p, edge, w)
  }

  // The drawings use the proportions of river-otter-red-fox.png. The two
  // animals have independent skeletons but share the app's animation clock.
  // Time is expressed in the original key drawing units. Sample the rig
  // between keys too, so eyelids, paws and contours have actual in-betweens.
  const phase = state === 'Idle' ? ((n % 20) * pi) / 10 : 0
  const stride = state === 'Walk' ? ((n % 6) * pi) / 3 : 0
  // The swing foot clears the ground as it passes the planted foot.
  const step = sin(stride)
  const swing = state === 'Walk' ? cos(stride) : 0
  const bend = state === 'Posture' ? (0.55 * n) / 47 + 0.45 * ease(n / 47) : 0
  const tuck = state === 'Sleep' ? 1 : state === 'Wake' ? 1 - ease(n / 15) : 0
  const rest = state === 'Sleep' ? ease(n / 15) : 0
  const pulse = n > 0 && n < 15 ? sin((n * pi) / 15) : 0
  const greet = state === 'Greet' ? ease(1.5 * pulse * pulse) : 0
  // Two unequal breaths. The chest leads, followed by the chin and paws.
  // Subtract the starting value so every track meets the neutral drawing.
  const wave = (lag) => sin(2 * phase - lag) + sin(lag)
  const breathe = (lag) => wave(lag) * (0.86 + 0.14 * sin(phase)) + 0.19 * sin(phase)
  const gesture = (t, start, peak, release, end) =>
    ease((t - start) / (peak - start)) * (1 - ease((t - release) / (end - release)))
  const idle = (...timing) => (state === 'Idle' ? gesture(n, ...timing) : 0)
  const stretchAt = (...timing) => (state === 'Stretch' ? gesture(n, ...timing) : 0)
  const reach = stretchAt(0, 6.8, 7.2, 15)
  const stretch = stretchAt(0.65, 7.15, 7.85, 14.6)
  const blink = fox ? idle(6.3, 7.1, 7.5, 8.65) : idle(5.9, 6.7, 7, 8.15)
  const sniff = fox ? 0 : idle(10, 11.6, 11.7, 13.9)
  const earFlick = fox ? idle(11.6, 12.7, 12.8, 14.7) - 0.26 * idle(14, 15, 15.1, 16.7) : 0
  const closed = Math.max(blink, ease((tuck - 0.16) / 0.48), stretchAt(3.6, 5.6, 9.2, 11.9))
  const tired = ease((bend - 0.13) / 0.61)
  const bounce = 5 * swing * swing
  const chest = 6.4 * breathe(0) + 6.2 * rest + 7 * reach + bounce
  const lift = (fox ? 7.8 : 7.2) * breathe(0.26) + bounce + 2.8 * rest - 1.35 * blink + sniff
  const sway = 2.7 * sin(phase) - 1.7 * wave(0.48)
  const wag = sin(phase - 0.65) + sin(0.65) + 0.23 * wave(0.94) + step
  // Adjust absolute Bezier control points above the hips. Supporting feet
  // and lower haunches stay fixed, even at full inhalation.
  function torso(d) {
    if (!chest && !sway) return d
    return d.replace(/(-?\d+(?:\.\d+)?) (-?\d+(?:\.\d+)?)/g, (_, x, y) => {
      const upper = ease((417 - y) / 225)
      const width = (+x - 322) * 0.005 * chest
      return +x + (sway * 0.7 + width) * upper + ' ' + (y - chest * upper)
    })
  }
  const mix = (up, lean, sleep) => up + (lean - up) * bend + (sleep - up) * tuck
  // Each pose has authored control points. Interpolate the spine and legs
  // separately from rigid head rotation and ear movement.
  function pose(up, lean, sleep) {
    const target = bend ? lean : sleep,
      amount = bend || tuck
    if (!amount) return up
    const number = /-?\d+(?:\.\d+)?/g
    const points = target.match(number)
    let i = 0
    const result = up.replace(number, (x) => lerp(+x, +points[i++], amount))
    if (i !== points.length || result.includes('NaN')) throw Error('Inconsistent path: ' + up)
    return result
  }
  // Keep the belly grounded throughout the roll from sleep to standing.
  // Interpolate the rig's contact height before rasterization, including
  // whiskers, so a reversed wake lands on precisely the sleeping drawing.
  const contact = [
    339, 339, 339, 338.5, 336.5, 333.5, 331.5, 331, 330.5, 330.5, 333, 335, 335.5, 336, 336, 336
  ]
  const at = state === 'Sleep' ? 0 : state === 'Wake' ? n : 15
  const k = Math.floor(at)
  const ground = fox ? 0 : 336 - lerp(contact[k], contact[Math.min(15, k + 1)], at - k)
  function finish() {
    // One soft outer contour, including where the neck flows into the head.
    const c = createCanvas(canvas.width, canvas.height),
      b = c.getContext('2d')
    // Outer band is in stage coordinates so both rigs have the same
    // apparent line weight, even though they use different drawing scales.
    const radius = portrait ? 7 : 8.7
    for (let i = 0; i < 24; i++) b.drawImage(canvas, radius * cos((i * pi) / 12), radius * sin((i * pi) / 12))
    b.globalCompositeOperation = 'source-in'
    b.fillStyle = '#74512d'
    b.fillRect(0, 0, c.width, c.height)
    b.globalCompositeOperation = 'source-over'
    b.drawImage(canvas, 0, 0)
    if (!fox) {
      const scale = 2 * zoom
      b.setTransform(scale, 0, 0, scale, portrait ? 208 : 18 + scale * hx, portrait ? 218 : 10 + scale * hy)
      b.rotate(tilt - 0.018 * wave(0.92) - 0.047 * sniff)
      b.strokeStyle = '#714a27'
      b.lineWidth = 3.6
      b.lineCap = 'round'
      b.stroke(
        new Path2D('M-45 22 Q-69 21 -91 34 M-42 31 Q-61 35 -74 48 M88 2 Q110 0 124 7 M90 12 Q108 14 121 25')
      )
    }
    b.resetTransform()
    b.globalCompositeOperation = 'source-atop'
    b.globalAlpha = 0.012
    b.drawImage(paper, 0, 0, 800, 720)
    const result = createCanvas(c.width, c.height),
      brush = result.getContext('2d')
    brush.filter = 'blur(1.12px)'
    brush.drawImage(c, 0, ground * 2)
    return result
  }
  // Match the turtle's flat upper lid, small rounded pupil and short mouth.
  // Feature sizes are in stage units and don't depend on the rig's zoom.
  function feature(path, w) {
    line(path, rim + 'db', w + 2.7)
    line(path, eye, w)
  }
  function eyelid(x, y, side) {
    local(x, y, -0.085 - 0.12 * bend, () => {
      g.scale(side / zoom, 1 / zoom)
      const open = 1 - closed
      const r = (side > 0 ? 7.9 : 7.3) + 1.15 * tired
      const lid = -(6.6 - 2.4 * tired)
      if (open > 0.04) {
        const p =
          'M' +
          -r +
          ' ' +
          lid +
          ' Q0 ' +
          (lid - 3) +
          ' ' +
          r +
          ' ' +
          lid +
          ' V0 C' +
          r +
          ' 11 ' +
          -r +
          ' 11 ' +
          -r +
          ' 0Z'
        g.save()
        g.scale(1, open)
        draw(p, grad(0, -8, 0, 8, '#624527', eye), rim + 'c4', 1.6)
        g.restore()
      }
      const h = lid * open
      const angle = (-0.45 - 1.6 * tired) * open
      const arch = lerp(-3.6 + 6.2 * tired, 9, closed)
      const d = 'M-9 ' + (h - angle) + ' Q0 ' + (h + arch) + ' 9 ' + (h + angle)
      const squint = ease((closed - 0.52) / 0.48)
      line(d, rim + Math.round(45 + 174 * squint).toString(16), 5.5 + 1.9 * squint)
      line(d, eye, 3.6 + 1.1 * squint)
    })
  }
  function smile(x, y, angle) {
    local(x, y, angle, () => {
      g.scale(1 / zoom, 1 / zoom)
      const curve = 5.2 - 5.2 * ease(bend / 0.29) - 6.4 * ease((bend - 0.34) / 0.55) + 1.6 * stretch
      feature('M-11 0 Q0 ' + curve + ' 11 0', 4.1)
    })
  }
  const fur = wash(270, 260, 248, light, coat)
  const cream = wash(357, 309, 137, '#f9dfc5', milk)

  const zoom = portrait ? (fox ? 0.776 : 0.76) : fox ? 0.633 : 0.709
  const headX = fox ? mix(345, 392, 342) : mix(354, 393, 355)
  const headY = fox ? mix(141, 265, 325) : mix(117, 271, 345)
  const hx = headX + sin(pi * (bend + tuck)) * 18 + sway + (fox ? 19 : -9) * stretch - 6 * greet + step * 4
  const hy = headY - lift - (fox ? 10 : 14) * stretch
  const tilt =
    mix(0, fox ? 0.43 : 0.25, fox ? 0.47 : 0.55) -
    0.029 * breathe(0.5) -
    0.021 * sniff +
    0.014 * blink +
    0.026 * step -
    (fox ? 0.25 : 0.12) * stretch +
    0.06 * greet
  g.translate(
    portrait ? (fox ? 108 : 104) - hx * zoom : fox ? 33 : 9,
    portrait ? (fox ? 132 : 109) - hy * zoom : fox ? 32 : 5
  )
  g.scale(zoom, zoom)
  const cover = portrait ? 1 : ease(1.45 * bend + 1.42 * tuck)
  function otterHead() {
    // The broad muzzle and ears rotate as a unit, whiskers come last.
    draw('M54 -34 C65 -64 103 -48 92 -19Z', coat, ink, 3)
    const forehead =
      'M-68 75 C-94 61 -115 36 -106 7 C-128 -11 -109 -39 -91 -30 C-57 -98 48 -99 83 -37 Q89 -25 95 -21 C123 7 104 43 67 59'
    const chin = ' C39 79 -36 97 -68 75'
    const mask = draw(forehead + chin, wash(-16, -32, 155, light, coat))
    g.save()
    g.clip(mask)
    draw('M-94 8 C-114 3 -103 -21 -88 -9 Q-83 -4 -94 8', grad(-103, -13, -92, 6, paw, coat))
    draw(
      'M-73 45 C-74 12 -48 -1 -20 5 C20 10 23 -18 63 -10 Q97 -7 111 16 L110 95 L-9 100 Q-24 77 -73 53Z',
      milk,
      rim + '78',
      2
    )
    line(forehead, '#fff1c768', 7)
    g.restore()
    line(forehead, grad(0, 32, 0, 74, ink, ink + '00'), 3.2)
    g.save()
    g.globalAlpha = cover
    line('M67 59' + chin, ink, 4.7)
    g.globalAlpha = (1 - cover) ** 7
    line('M-12 84 Q13 84 42 72', milk, 6)
    g.restore()
    eyelid(-25, 0, 1)
    eyelid(65, -11, -1)
    draw('M17 7 C17 1 40 -2 40 5 Q39 11 30 14 Q23 14 17 7Z', eye)
    smile(29, 29, -0.095)
  }

  function otterBody() {
    // Haunches stay planted while the spine arcs forwards. As the otter
    // settles onto its belly, the tail comes around the near side of the hip.
    const back = pose(
      'M268 162 C350 228 218 288 221 375 C219 487 488 478 429 313 Q435 277 410 232 Q394 183 414 144',
      'M342 207 C249 199 143 263 138 373 C135 487 399 477 359 355 Q342 325 362 307 Q412 306 433 294',
      'M340 290 C223 189 86 256 53 376 C21 488 289 456 338 440 Q355 437 383 420 Q408 382 433 355'
    )
    if (tuck < 1)
      local(225 - 122 * tuck, 390 + 7 * tuck, 0.04 * wag + 0.03 * stretch, () => {
        g.scale(1 - 0.9 * ease((tuck - 0.32) / 0.4), 1 - 0.58 * tuck)
        layer(
          'M34 -64 C-11 66 -100 -69 -171 51 Q-177 69 -161 61 C-98 28 -42 94 74 51Z',
          grad(0, -11, 0, 69, coat, shade),
          () => draw('M-183 64 Q-130 20 -86 37 T60 18 V93 H-180Z', '#81431c22')
        )
      })
    const shift = -65 * bend - 110 * tuck
    for (const far of [true, false]) {
      if (far) {
        if (tuck < 0.78)
          local(shift, -22 * tuck, 0, () => draw('M336 301 Q477 366 411 440 L323 444Z', shade, ink, 3))
      } else {
        layer(
          torso(back) + 'Z',
          fur,
          () => {
            draw(
              torso(
                pose(
                  'M267 148 C350 202 356 278 333 351 Q321 425 312 452 C425 452 446 362 420 256 Q388 192 415 139Z',
                  'M307 257 C356 307 253 292 269 374 Q295 426 272 456 C363 448 308 367 367 329 Q410 315 444 303Z',
                  'M295 337 C323 404 246 357 197 356 Q221 396 176 453 C294 455 342 447 385 415 Q414 393 422 386Z'
                )
              ),
              cream,
              rim + '77',
              2
            )
            draw('M51 367 Q143 497 444 404 L421 493 H49Z', '#9b542022')
          },
          ink,
          3.6
        )
        local(shift - 21 * tuck, -22 * tuck, 0, () => {
          const thigh = 'M287 340 C350 339 361 406 335 436 Q302 460 254 440 Q212 413 225 366Z'
          draw(thigh, grad(310, 336, 326, 370, coat + '00', coat))
          line('M287 340 C350 339 361 406 335 436', grad(286, 350, 346, 412, ink + '00', ink + 'bb'), 5)
        })
      }
      const side = far ? 1 : -1
      local((far ? 400 : 308) + shift + side * step * 17, far ? 437 : 443, side * 0.04 * step, () => {
        g.translate(0, -Math.max(0, side * swing) * 13 - 7 * tuck)
        const foot = 1 - ease((tuck - 0.2) / 0.26)
        if (!foot) return
        g.scale(foot, foot)
        draw('M-46 7 C-15 -10 28 -30 51 4 Q61 18 32 16 Q-41 18 -46 7Z', far ? shade : '#91653e', ink, 4)
      })
    }
    // Both front paws meet at the chest. The elbows extend as the neck drops.
    const far = pose(
      'M407 222 C445 271 436 308 402 319 C378 324 377 295 396 277 Q416 253 407 222',
      'M368 284 C344 329 372 397 336 406 C312 409 317 366 322 339 Q335 301 368 284',
      'M355 394 C380 400 470 421 429 448 C414 464 356 460 352 440 Q352 425 355 394'
    )
    const near = pose(
      'M307 258 C319 307 351 301 366 318 C405 338 407 295 369 270 Q349 260 337 236',
      'M218 300 C216 344 285 401 288 409 C325 439 331 391 304 365 Q285 340 282 287',
      'M86 363 C152 426 270 410 312 450 C364 466 403 454 368 433 Q268 374 193 376'
    )
    const rotate = (arm, x, y, angle, color) => {
      local(x, y, angle, () => {
        g.translate(-x + 1.7 * sin(phase), -y - 5.5 * breathe(0.39) - 0.55 * bounce - 3 * reach - 0.65 * rest)
        const border = grad(0, y - 4, 0, y + 29, ink + '00', ink)
        draw(arm, grad(0, y - 3, 0, y + 25, color + '00', color), border, 4.9)
      })
    }
    rotate(
      far,
      397,
      mix(233, 297, 406),
      -1.48 * stretchAt(0.6, 6.9, 7.6, 14.5) - 1.94 * greet + greet * 0.22 * sin(1.5 * n) - 0.2 * step,
      '#986844'
    )
    rotate(near, 326, mix(246, 308, 384), 2.47 * stretchAt(1, 7.4, 8, 15) + 0.2 * step, coat)
  }
  function otterTail() {
    if (tuck <= 0.4) return
    const t = ease((tuck - 0.4) / 0.55)
    local(155 - 100 * t, 441 - 61 * t, 0, () => {
      g.scale(t, t)
      const d = 'M7 -2 C32 52 214 4 248 63 Q257 80 232 78 C162 69 -17 127 5 -2'
      draw(d, grad(0, -2, 0, 80, coat, shade), grad(0, 0, 0, 43, ink + '00', ink), 4)
    })
  }
  function foxHead() {
    // Ear bases move with the skull. The pinnae fold back independently.
    const fold = ease(bend) + 0.15 * tuck
    for (const side of [1, -1]) {
      const near = side === -1
      local(
        near ? -47 : 30,
        near ? -42 : -50,
        (near ? -0.15 : 0.17) +
          (near ? -1.25 : 0.83) * fold +
          side *
            (0.024 * wave(0.95) +
              0.024 * step +
              (near ? 0.16 : 0.046) * earFlick +
              0.065 * blink +
              0.09 * reach),
        () => {
          g.scale(side, 1)
          layer(
            'M-40 -14 C-30 -42 27 -89 41 -85 C55 -83 51 5 31 47Z',
            grad(0, -60, 0, 23, shade, light),
            () => {
              draw('M-15 -56 L52 -104 L68 -14 L37 -31 L30 -25 L25 -38 L19 -34Z', paw)
              draw('M-18 -18 Q25 -74 31 -59 Q41 -36 26 15Z', milk)
              draw('M17 -8 L23 -33 L13 -24 L12 -31 L2 -10Z', '#e6b37866')
            }
          )
        }
      )
    }
    const brow =
      'M-33 71 Q-78 76 -101 56 Q-93 57 -88 52 Q-132 44 -118 32 C-88 12 -83 -91 -2 -91 Q69 -95 95 -37 C106 -15 122 -22 120 2 Q115 45 58 62'
    const jaw = ' Q27 76 -33 71'
    const mask = draw(brow + jaw, wash(0, -37, 128, light, coat))
    g.save()
    g.clip(mask)
    draw('M-121 35 C-76 47 -65 2 -22 6 C19 11 34 -19 72 -10 Q105 -8 123 4 V80 H-124Z', milk, rim + '85', 2)
    draw('M-114 45 Q-96 54 -61 48 Q-81 55 -89 64Z', '#d6976055')
    line(brow, '#fff1c768', 7)
    g.restore()
    line(brow, ink, 4)
    g.save()
    g.globalAlpha = cover
    line('M58 62' + jaw, ink, 4.8)
    g.globalAlpha = (1 - cover) ** 7
    line('M-21 72 Q11 74 42 67', milk, 6)
    g.restore()
    eyelid(-30, 2, 1)
    eyelid(72, -11, -1)
    smile(37, 32, -0.115)
    draw('M24 9 C24 3 49 -1 49 6 Q48 13 39 16 Q29 16 24 9Z', eye)
  }

  function foxBody() {
    const back = pose(
      'M278 169 C322 280 182 268 193 378 Q204 463 352 443 C394 354 390 247 403 164Z',
      'M319 192 C210 198 150 306 178 379 Q207 460 322 439 C357 360 379 324 409 242Z',
      'M359 299 C229 202 62 289 62 395 Q65 495 266 473 C347 451 394 401 410 343Z'
    )
    layer(torso(back), fur, () => {
      draw('M61 346 Q115 495 353 374 L369 490 H61Z', '#a6581f24')
      const leg = pose(
        'M234 338 C265 311 325 320 310 425 Q297 465 252 432',
        'M214 320 C245 296 302 329 286 423 Q261 449 231 427',
        'M123 349 C163 295 249 336 257 414 Q189 472 119 446'
      )
      draw(leg, grad(226, 335, 281, 448, light + '00', shade))
      line(leg, grad(211, 320, 301, 351, ink + '00', ink + '88'), 5)
    })
    local(300 - 32 * bend, 449 - 32 * tuck, 0, () => {
      const s = 1 - 0.95 * ease(tuck * 2.4)
      g.scale(s, s)
      draw('M-54 4 C-37 -8 37 -25 46 9 Q50 23 -41 15Z', paw, ink, 4)
    })
    // Front legs have a fixed wrist at the grass line. Crouching rotates
    // the upper arm and folds the elbow instead of sliding the paws down.
    for (const far of [true, false]) {
      const s = far ? 1 : -1
      local((far ? 349 : 309) + step * s * 13, 299 + 19 * tuck, 0, () => {
        g.translate(0, -13 * Math.max(0, swing * s))
        g.scale(1, 1 - 0.46 * ease((tuck - 0.54) / 0.43))
        const leg = pose(
          'M-10 -19 C9 24 10 151 29 161 Q39 172 71 168 Q89 164 72 146 Q64 140 53 139 C44 110 50 17 46 -13',
          'M-8 -11 C-29 46 8 144 29 161 Q39 172 71 168 Q89 164 72 146 Q64 140 53 139 C45 99 12 34 50 2',
          'M-29 1 C-35 16 -34 119 -6 141 Q26 159 48 148 Q57 133 45 111 Q29 91 4 76 C-3 49 -7 16 5 8'
        )
        local(14, 0, far ? -1.26 * greet + greet * 0.17 * sin(n * 1.5) : 0, () => {
          g.translate(-14, 0)
          g.transform(1, 0, (far ? 0.36 : 0.28) * stretch, 1, 3 * stretch, 0)
          const p = draw(leg, far ? shade : grad(0, -16, 0, 28, coat + '00', coat))
          g.save()
          g.clip(p)
          draw(
            'M-36 19 Q-6 32 11 25 Q27 24 36 37 Q43 27 56 27 L95 19 L119 196 H-42Z',
            grad(0, 21, 0, 159, far ? '#865737' : '#9b6740', far ? '#714b2c' : paw)
          )
          g.restore()
          line(p, grad(0, -15, 0, 39, ink + '00', ink), 4.7)
        })
      })
    }
    const ruff = pose(
      'M340 164 Q275 237 337 273 Q332 261 336 255 Q364 287 353 362 Q423 298 404 277 Q411 287 411 299 Q446 262 409 227 Q428 234 432 248 Q441 225 392 162Z',
      'M317 222 Q238 280 302 324 Q299 307 306 305 Q329 320 324 365 Q386 335 380 307 Q390 312 389 323 Q415 310 403 278 Q412 281 423 289 Q420 264 380 245Z',
      'M291 309 Q207 359 268 396 Q270 392 271 380 Q290 405 281 437 Q340 456 351 412 Q357 417 361 423 Q398 422 392 387 Q404 390 410 396 Q402 366 358 331Z'
    )
    draw(torso(ruff), cream, rim + '77', 2)
    line(torso(ruff.slice(0, -1)), grad(319, 260, 413, 293, '#a5663144', ink), 4.7)
  }
  function foxTail() {
    const tip = 7.5 * Math.max(0, wag) ** 1.4 + 4 * reach
    const tail = pose(
      `M211 347 C134 312 64 370 62 427 C59 478 144 482 235 471 Q276 465 307 ${472 - tip} C325 ${478 - tip} 290 ${328 - tip * 0.8} 121 379`,
      'M185 338 C111 318 45 385 55 439 C66 484 152 484 222 470 Q264 459 300 472 C326 482 294 337 120 379',
      'M186 347 C111 333 53 365 69 421 C99 484 257 485 356 456 Q457 430 440 376 C422 443 218 320 119 397'
    )
    const root = pose(' L214 410 L211 347', ' L204 409 L185 338', ' L194 411 L186 347')
    const p = draw(tail + root, wash(158, 380, 123, light, coat))
    g.save()
    g.clip(p)
    local(194 + 93 * tuck, 392 - 0.37 * tip, 0, () => {
      draw(
        'M68 -31 Q27 -30 4 -17 Q20 -16 27 -9 Q0 -8 -24 13 L2 27 Q-19 43 -49 49 Q-34 66 -11 66 L-46 82 L-8 126 H294 V-100Z',
        grad(-4, -4, 25, 92, '#f8dfc3', '#f0d1ae'),
        rim + '77',
        2
      )
    })
    draw('M44 397 Q86 507 235 473 Q374 440 471 432 V511 H49Z', '#a9572220')
    g.restore()
    line(tail, grad(145, 367, 212, 395, ink + '00', ink), 5.6)
  }

  if (!portrait) {
    if (fox) foxBody()
    else otterBody()
  }
  local(hx, hy, tilt, fox ? foxHead : otterHead)
  if (!portrait) {
    if (fox) foxTail()
    else otterTail()
  }
  return finish()
}
const animals = ['Otter', 'Fox']
function save(c, n) {
  fs.writeFileSync(path.join(out, n + '.png'), c.toBuffer('image/png'))
}
const sample = createCanvas(1440, 864),
  ctx = sample.getContext('2d')
ctx.fillStyle = '#F8F1DD'
ctx.fillRect(0, 0, 1440, 864)
for (const [i, s] of animals.entries()) {
  const poses = [
    ['Idle', 0],
    ['Posture', 22],
    ['Posture', 47],
    ['Sleep', 0],
    ['Stretch', 7],
    ['Head', 0],
    ['Wake', 6],
    ['Wake', 9],
    ['Walk', 2],
    ['Greet', 6]
  ]
  poses.forEach(([a, n], j) => {
    const f = render(s, a, n)
    ctx.drawImage(
      f,
      (j % 5) * 288 + (a === 'Head' ? 36 : 0),
      i * 432 + Math.floor(j / 5) * 216,
      a === 'Head' ? 216 : 240,
      216
    )
  })
}
save(sample, 'poses')
if (process.argv.includes('--install')) {
  const names = new Map()
  const targets = new Map()
  // The regular sheets contain actual playback drawings. Older Companion
  // aliases use key times, except CompanionWake which carries all 48 steps.
  const counts = { Idle: 60, Walk: 18, Stretch: 46, Sleep: 16 }
  for (const folder of ['OtterSprites', 'SpeciesSprites', 'OtterHeads', 'SpeciesHeads']) {
    const dir = 'Resources/' + folder + '.xcassets'
    const items = new Set(fs.readdirSync(dir))
    if (folder.endsWith('Sprites')) {
      const species = folder === 'OtterSprites' ? 'Otter' : 'Fox'
      for (const [state, count] of Object.entries(counts))
        for (let i = 0; i < count; i++) items.add(species + state + i + '.imageset')
    }
    if (folder === 'SpeciesSprites')
      for (const species of animals)
        for (let i = 0; i < 48; i++) items.add(species + 'CompanionWake' + i + '.imageset')
    for (const item of items) {
      const m =
        /^(Otter|Fox)(Companion)?(Head|Idle|Posture|ForwardLean|Stretch|Walk|Greet|Wake|Sleep)(\d*)\.imageset$/.exec(
          item
        )
      if (!m) continue
      const base = dir + '/' + item
      const filename = fs.existsSync(base + '/Contents.json')
        ? JSON.parse(fs.readFileSync(base + '/Contents.json')).images.find((i) => i.filename).filename
        : item.replace('.imageset', '.png')
      const target = base + '/' + filename
      const state = m[3] === 'ForwardLean' ? 'Posture' : m[3]
      const frame = Number(m[4])
      let n = frame
      if (m[2] && state === 'Wake') n = (frame * 15) / 47
      if (!m[2] && ['Idle', 'Walk', 'Stretch'].includes(state)) n = frame / 3
      const key = m[1] + state + n
      if (!names.has(key)) {
        const c = render(m[1], state, n),
          w = c.width,
          h = c.height,
          p = c.getContext('2d').getImageData(0, 0, w, h).data
        let x1 = w,
          y1 = h,
          x2 = 0,
          y2 = 0
        for (let j = 3; j < p.length; j += 4)
          if (p[j] > 5) {
            const x = (j >> 2) % w,
              y = Math.floor((j >> 2) / w)
            x1 = Math.min(x, x1)
            x2 = Math.max(x, x2)
            y1 = Math.min(y, y1)
            y2 = Math.max(y, y2)
          }
        if (Math.min(x1, y1, w - 1 - x2, h - 1 - y2) < 6 || x2 - x1 < 250) throw Error([key, x1, x2, y1, y2])
        names.set(key, c.toBuffer('image/png'))
      }
      targets.set(target, key)
    }
  }
  for (const a of animals)
    for (const [s, t] of [
      ['Posture0', 'Idle0'],
      ['Sleep0', 'Wake0'],
      ['Idle0', 'Wake15'],
      ['Stretch0', 'Idle0'],
      ['Stretch15', 'Idle0']
    ])
      if (!names.get(a + s).equals(names.get(a + t))) throw Error(a + s + ' / ' + t)
  for (const a of animals) {
    for (const [state, period] of [
      ['Idle', 20],
      ['Walk', 6]
    ]) {
      if (
        !render(a, state, period)
          .toBuffer('image/png')
          .equals(names.get(a + state + 0))
      )
        throw Error('Loop seam: ' + a + state)
    }
  }
  for (const [target, key] of targets) {
    const dir = path.dirname(target)
    const meta = path.join(dir, 'Contents.json')
    if (!fs.existsSync(meta)) {
      fs.mkdirSync(dir, { recursive: true })
      fs.writeFileSync(
        meta,
        JSON.stringify({
          images: [{ filename: path.basename(target), idiom: 'universal' }],
          info: { author: 'xcode', version: 1 }
        })
      )
    }
    const bytes = names.get(key)
    if (!fs.existsSync(target) || !fs.readFileSync(target).equals(bytes)) fs.writeFileSync(target, bytes)
  }
  console.log(names.size + ' frames verified')
}

for (const a of animals) save(render(a), a + 'Idle')
