#!/usr/bin/env node
// Diagnostic for the Disk exact-view engine on the test runner (scripts/ci/tests.sh probe).
// It converts one docx with LibreOffice WASM in headless Chromium, outside the Disk
// suite, and prints every engine log line with a time. The nightly engine tests stall
// on the runner and nowhere else (2026-12-16); this shows where.
//   PROBE_RUNS=3  PROBE_BUDGET=240 (s per run)  PROBE_MODES=url,blob,pool,wait  PROBE_ARGS="--flag ..."
// ponytail: a probe, not a test. Delete it when the stall is found.
import http from 'node:http'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const WEB = path.join(ROOT, 'ui/web')
const PKG = path.join(WEB, 'node_modules/@matbee/libreoffice-converter')
const { chromium } = createRequire(path.join(WEB, 'package.json'))('playwright')
const PORT = 4690

const OPENER = `<!doctype html><button id="go" onclick="window.open('/engine.html'+location.search,'engine','popup,width=420,height=160')">go</button>`
// ?blob=1 loads the files the way the product does: bytes first, then blob: URLs.
const ENGINE = `<!doctype html><div id="s">start</div><script type="module">
import { WorkerBrowserConverter } from '/pkg/dist/browser.js'
const t0 = performance.now(), el = document.getElementById('s')
const say = (m) => { el.textContent = m; console.log('PROBE ' + Math.round(performance.now() - t0) + 'ms ' + m) }
const files = { sofficeJs: '/pkg/wasm/soffice.js', sofficeWasm: '/pkg/wasm/soffice.wasm', sofficeData: '/pkg/wasm/soffice.data', sofficeWorkerJs: '/pkg/wasm/soffice.worker.js', browserWorkerJs: '/pkg/dist/browser.worker.global.js' }
const q = new URLSearchParams(location.search)
try {
  if (q.has('pool')) files.sofficeJs += '?pool=' + q.get('pool')
  if (q.has('blob')) for (const [k, u] of Object.entries(files)) {
    const name = u.split("?")[0]; const type = name.endsWith(".js") ? "text/javascript" : name.endsWith(".wasm") ? 'application/wasm' : 'application/octet-stream'
    files[k] = URL.createObjectURL(new Blob([await (await fetch(u)).arrayBuffer()], { type }))
  }
  const c = new WorkerBrowserConverter({ ...files, verbose: true, onProgress: (p) => say("progress " + JSON.stringify(p)) })
  say('init'); await c.initialize(); say('initialized')
  if (q.has('wait')) { await new Promise((r) => setTimeout(r, Number(q.get('wait')))); say('waited') }
  const bytes = new Uint8Array(await (await fetch('/plan.docx')).arrayBuffer())
  for (let i = 0; i < 2; i++) { const r = await c.convert(bytes, { outputFormat: 'pdf' }, 'plan.docx'); say('converted ' + i + ' bytes=' + r.data.length) }
  say('DONE')
} catch (e) { say('FAILED ' + (e && e.message)) }
</script>`

// Only these files are served.
const SERVED = { "/plan.docx": path.join(WEB, "e2e/disk/fixtures/plan.docx") }
for (const f of ["dist/browser.js", "dist/browser.worker.global.js", "wasm/soffice.js", "wasm/soffice.wasm", "wasm/soffice.data", "wasm/soffice.worker.js"]) SERVED["/pkg/" + f] = path.join(PKG, f)
const ISOLATED = { 'Cross-Origin-Opener-Policy': 'same-origin', 'Cross-Origin-Embedder-Policy': 'require-corp', 'Cross-Origin-Resource-Policy': 'same-origin' }
const send = (res, type, body) => { res.writeHead(200, { ...ISOLATED, 'Content-Type': type, 'Content-Length': Buffer.byteLength(body) }); res.end(body) }
const server = http.createServer((req, res) => {
  const p = decodeURIComponent(new URL(req.url, 'http://x').pathname)
  if (p === '/') return send(res, 'text/html', OPENER)
  if (p === '/engine.html') return send(res, 'text/html', ENGINE)
  const file = SERVED[p]
  const pool = Number(new URL(req.url, 'http://x').searchParams.get('pool'))
  if (pool && p === '/pkg/wasm/soffice.js') return send(res, 'text/javascript', fs.readFileSync(file, 'utf8').replace('var pthreadPoolSize=4', 'var pthreadPoolSize=' + pool))
  if (!file || !fs.existsSync(file)) { res.writeHead(404, ISOLATED); return res.end() }
  const type = file.endsWith('.js') ? 'text/javascript' : file.endsWith('.wasm') ? 'application/wasm' : 'application/octet-stream'
  res.writeHead(200, { ...ISOLATED, 'Content-Type': type, 'Content-Length': fs.statSync(file).size })
  fs.createReadStream(file).pipe(res)
}).listen(PORT, "127.0.0.1")

const runs = Number(process.env.PROBE_RUNS || 3)
const budget = Number(process.env.PROBE_BUDGET || 240) * 1000
const modes = (process.env.PROBE_MODES || 'url,blob').split(',')
const args = (process.env.PROBE_ARGS || '').split(' ').filter(Boolean)
console.log(`probe: cpus=${os.cpus().length} model="${os.cpus()[0]?.model}" mem=${Math.round(os.totalmem() / 2 ** 30)}GiB args=${JSON.stringify(args)}`)

// url: plain URLs. blob: as the product loads. pool: 16 prewarmed engine threads, not 4.
// wait: 120 s between start and the first conversion. Any other mode is a raw query string.
const QUERY = { url: '', blob: '?blob=1', pool: '?pool=16', wait: '?wait=120000' }
let bad = 0
for (const mode of modes) for (let n = 1; n <= runs; n++) {
  const browser = await chromium.launch({ args })
  const t0 = Date.now()
  const log = (m) => console.log(`[${mode} ${n}] ${((Date.now() - t0) / 1000).toFixed(1)}s ${m}`)
  const ctx = await browser.newContext()
  const page = await ctx.newPage()
  await page.goto(`http://localhost:${PORT}/${QUERY[mode] ?? '?' + mode}`)
  // Listeners go on before the window opens, so no early line is lost.
  ctx.on('console', (m) => { const t = m.text(); if (!t.includes('no style sheet found') && !t.includes('convertIsoNamesToLanguage')) log(t.slice(0, 200)) })
  ctx.on('weberror', (e) => log('PAGEERROR ' + e.error().message))
  const [engine] = await Promise.all([ctx.waitForEvent('page'), page.click('#go')])
  engine.on('crash', () => log('CRASH'))
  await page.bringToFront() // the Disk tab stays in front in the suite
  log('chromium=' + browser.version())
  try {
    log(await engine.evaluate(() => `hardwareConcurrency=${navigator.hardwareConcurrency} isolated=${crossOriginIsolated}`, null))
    await engine.waitForFunction(() => /DONE|FAILED/.test(document.getElementById('s')?.textContent || ''), null, { timeout: budget })
    const result = await engine.textContent("#s")
    if (result.startsWith("FAILED")) bad++
    log("RESULT " + result)
  } catch {
    bad++
    log('RESULT STALLED at: ' + await engine.textContent('#s').catch(() => '?'))
  }
  await browser.close()
}
server.close()
console.log(`probe: ${bad} of ${modes.length * runs} runs stalled or failed`)
process.exit(bad ? 1 : 0)
