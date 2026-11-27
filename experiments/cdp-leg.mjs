// CDP 通道实验脚本：定位 -> 点击 -> 验证 -> 截图，并输出各步耗时
// 用法: node cdp-leg.mjs <port> <tabText> [outPng]
import { writeFileSync } from 'node:fs'

const port = Number(process.argv[2] ?? 9224)
const tabText = process.argv[3] ?? '语义解析'
const outPng = process.argv[4] ?? 'cdp-leg.png'

const t = () => Number(process.hrtime.bigint() / 1000n) / 1000 // ms
const timings = {}

const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()
const page = list.find((x) => x.type === 'page')
if (!page) {
  console.log(JSON.stringify({ ok: false, error: 'no page target' }))
  process.exit(2)
}

const ws = new WebSocket(page.webSocketDebuggerUrl)
await new Promise((res, rej) => {
  ws.addEventListener('open', res, { once: true })
  ws.addEventListener('error', rej, { once: true })
})

let seq = 0
const pending = new Map()
ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data)
  const p = pending.get(m.id)
  if (!p) return
  pending.delete(m.id)
  m.error ? p.rej(new Error(`${m.error.message} (${m.error.code})`)) : p.res(m.result)
})

function send(method, params = {}) {
  return new Promise((res, rej) => {
    const id = ++seq
    pending.set(id, { res, rej })
    ws.send(JSON.stringify({ id, method, params }))
  })
}

async function evalJs(expression) {
  const r = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true })
  if (r.exceptionDetails) throw new Error(r.exceptionDetails.text ?? 'eval failed')
  return r.result.value
}

// 1. 建立控制通道
let t0 = t()
await Promise.all([send('Runtime.enable'), send('Page.enable'), send('DOM.enable')])
timings.connect = +(t() - t0).toFixed(1)

// 2. DOM 探查（等价于"定位"）
t0 = t()
const probe = await evalJs(`(() => {
  const all = [...document.querySelectorAll('*')]
  const leaves = all.filter(e => e.children.length === 0 && e.textContent.trim())
  const clickable = [...document.querySelectorAll('button, [role=button], a, .ant-tabs-tab, .ant-btn')]
  const inputs = [...document.querySelectorAll('input, textarea')]
  return {
    title: document.title,
    url: location.href,
    viewport: { w: innerWidth, h: innerHeight, dpr: devicePixelRatio },
    leafTextCount: leaves.length,
    clickableCount: clickable.length,
    inputCount: inputs.length,
    navTexts: clickable.map(e => e.textContent.trim()).filter(Boolean).slice(0, 20),
    head: document.body.innerText.replace(/\\s+/g, ' ').slice(0, 220)
  }
})()`)
timings.probe = +(t() - t0).toFixed(1)

// 3. 按可见文本定位目标
t0 = t()
const rect = await evalJs(`(() => {
  const target = ${JSON.stringify(tabText)}
  const cand = [...document.querySelectorAll('*')].filter(e =>
    e.children.length === 0 && e.textContent.trim() === target)
  const el = cand[0]
  if (!el) return null
  el.scrollIntoView({ block: 'center' })
  const r = el.getBoundingClientRect()
  return { x: r.x + r.width / 2, y: r.y + r.height / 2, w: r.width, h: r.height, hit: el.tagName }
})()`)
timings.locate = +(t() - t0).toFixed(1)
if (!rect) {
  console.log(JSON.stringify({ ok: false, error: `text not found: ${tabText}`, probe }, null, 2))
  process.exit(3)
}

// 4. 派发真实鼠标事件（浏览器输入管线，页面坐标）
t0 = t()
await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: rect.x, y: rect.y })
await send('Input.dispatchMouseEvent', { type: 'mousePressed', x: rect.x, y: rect.y, button: 'left', clickCount: 1 })
await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: rect.x, y: rect.y, button: 'left', clickCount: 1 })
timings.click = +(t() - t0).toFixed(1)

// 5. 验证：轮询 DOM 直到标题/内容变化
t0 = t()
let after = null
for (let i = 0; i < 40; i++) {
  after = await evalJs(`(() => {
    const active = document.querySelector('.ant-tabs-tab-active')
    const h = document.querySelector('h1,h2,h3,.ant-typography')
    return {
      activeTab: active ? active.textContent.trim() : null,
      heading: h ? h.textContent.trim().slice(0, 60) : null,
      bodyHead: document.body.innerText.replace(/\\s+/g, ' ').slice(0, 160)
    }
  })()`)
  if (after.activeTab === tabText) break
  await new Promise((r) => setTimeout(r, 100))
}
timings.verify = +(t() - t0).toFixed(1)

// 6. 页面截图（协议层，不受窗口遮挡影响）
t0 = t()
const shot = await send('Page.captureScreenshot', { format: 'png' })
writeFileSync(outPng, Buffer.from(shot.data, 'base64'))
timings.screenshot = +(t() - t0).toFixed(1)

const ok = after.activeTab === tabText
console.log(
  JSON.stringify(
    {
      ok,
      channel: 'cdp',
      tab: tabText,
      rect,
      timingsMs: timings,
      totalMs: +Object.values(timings).reduce((a, b) => a + b, 0).toFixed(1),
      probe,
      after,
      screenshot: outPng
    },
    null,
    2
  )
)
ws.close()
