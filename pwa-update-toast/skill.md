# PWA 自动更新检测 + 用户提示刷新

为 React + Vite 项目添加 PWA 新版本检测，用户可感知并手动刷新更新。

## 适用场景

- 使用 Vite PWA (`vite-plugin-pwa`) 的 Web 应用
- 需要用户知道有新版本，并主动刷新
- 避免 Service Worker 自动更新导致页面突然刷新
- 需要用户主动点一下就确认线上是否更新，并且 SW 异常时也能得出结论

## 核心问题

### 1. `generateSW` 模式无法处理 `SKIP_WAITING`

Vite PWA 默认 `generateSW` 模式自动生成的 Service Worker **不监听 `message` 事件**。用户点击"刷新"发送 `SKIP_WAITING` 消息会被忽略，新 Service Worker 永远不会激活。

**解决方案**：使用 `injectManifest` 策略 + 自定义 Service Worker。

### 2. 版本检测时机

Service Worker 在后台检查更新，页面加载后 3 秒开始检测，每 5 分钟轮询一次。用户先看到旧版本，检测到更新后显示提示。

### 3. 构建时间缓存问题

`vite.config.ts` 中的函数在 Vite 进程启动时执行一次，如果部署平台有构建缓存，构建时间不会更新。

**解决方案**：使用 `__APP_BUILD_TIME__` 全局变量，每次构建时重新注入。

## 文件结构

```
project/
├── src/
│   ├── sw.ts                    # 自定义 Service Worker
│   ├── version.json             # 构建前脚本生成；编译进包并发到 dist 根
│   ├── components/
│   │   ├── UpdateToast.tsx      # 自动检测到的新版本提示
│   │   └── UpdateCheckButton.tsx# 手动强制检查按钮（主页/子页共用）
│   ├── lib/
│   │   ├── update-check.ts      # 版本清单 + SW 双通道检查与应用更新
│   │   └── sw-register.ts       # updateViaCache:'none' 注册
│   ├── App.tsx                  # 挂载 UpdateToast / UpdateCheckButton
│   └── main.tsx                 # (可选) 手动注册 SW
├── scripts/generate-version.js  # 构建前生成 src/version.json
├── vite.config.ts               # Vite PWA 配置 + emit dist/version.json
└── package.json
```

## 配置步骤

### 1. 自定义 Service Worker (`src/sw.ts`)

```typescript
/// <reference lib="WebWorker" />
import { precacheAndRoute, cleanupOutdatedCaches } from 'workbox-precaching'

declare const self: ServiceWorkerGlobalScope

// 预缓存所有构建产物（Vite PWA 自动注入 __WB_MANIFEST）
precacheAndRoute(self.__WB_MANIFEST)

// 清理旧缓存
cleanupOutdatedCaches()

// 监听 SKIP_WAITING 消息 —— 关键！generateSW 模式没有这段代码
self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    self.skipWaiting()
  }
})
```

### 2. Vite 配置 (`vite.config.ts`)

```typescript
import { VitePWA } from 'vite-plugin-pwa'

export default defineConfig({
  plugins: [
    VitePWA({
      registerType: 'prompt',           // prompt 模式，不自动更新
      injectRegister: 'auto',           // 自动注入 SW 注册代码
      strategies: 'injectManifest',     // 使用自定义 SW
      srcDir: 'src',
      filename: 'sw.ts',
      injectManifest: {
        injectionPoint: undefined,      // 禁用默认注入点，手动控制
        globPatterns: ['**/*.{js,css,html,ico,png,svg}'],
      },
      manifest: {
        // ... manifest 配置
      }
    })
  ],
  define: {
    '__APP_BUILD_TIME__': JSON.stringify(new Date().toISOString()),
    '__APP_VERSION__': JSON.stringify(pkg.version),
  },
})
```

**关键配置**：
- `registerType: 'prompt'` — 不自动激活新 SW，等待用户操作
- `strategies: 'injectManifest'` — 使用自定义 SW 替代自动生成
- `injectionPoint: undefined` — 禁用默认注入点，避免冲突

### 3. 更新提示组件 (`src/components/UpdateToast.tsx`)

```typescript
import { useState, useEffect } from 'react'
import { RefreshCw } from 'lucide-react'

export default function UpdateToast() {
  const [show, setShow] = useState(false)

  useEffect(() => {
    if (!('serviceWorker' in navigator)) return

    const handleUpdate = (reg: ServiceWorkerRegistration) => {
      reg.addEventListener('updatefound', () => {
        const newWorker = reg.installing
        if (!newWorker) return

        newWorker.addEventListener('statechange', () => {
          // 新 Worker 已安装且等待中
          if (newWorker.state === 'installed' && navigator.serviceWorker.controller) {
            console.log('[PWA] 新版本可用')
            setShow(true)
          }
        })
      })
    }

    // 注册后监听更新
    navigator.serviceWorker.ready.then((reg) => {
      handleUpdate(reg)
      // 3 秒后检查更新
      setTimeout(() => reg.update().catch(console.error), 3000)
    })

    // 每 5 分钟轮询
    const interval = setInterval(() => {
      navigator.serviceWorker.ready.then((reg) => reg.update().catch(console.error))
    }, 5 * 60 * 1000)

    return () => clearInterval(interval)
  }, [])

  const handleRefresh = async () => {
    const reg = await navigator.serviceWorker.ready
    const newWorker = reg.waiting
    if (newWorker) {
      // 发送消息让新 SW 跳过等待 —— 需要自定义 SW 监听此消息
      newWorker.postMessage({ type: 'SKIP_WAITING' })
      // 新 SW 激活后刷新页面
      navigator.serviceWorker.addEventListener('controllerchange', () => {
        window.location.reload()
      })
    }
    setShow(false)
  }

  if (!show) return null

  return (
    <div className="fixed bottom-4 left-1/2 -translate-x-1/2 z-50">
      <div className="flex items-center gap-3 bg-gray-900/95 text-white px-4 py-3 rounded-xl shadow-lg">
        <span className="text-sm">新版本可用</span>
        <button onClick={handleRefresh} className="px-3 py-1.5 bg-white/20 rounded-lg text-sm">
          <RefreshCw className="w-3.5 h-3.5 inline mr-1" />
          点击刷新
        </button>
      </div>
    </div>
  )
}
```

### 4. 挂载组件 (`App.tsx`)

```tsx
import UpdateToast from '@/components/UpdateToast'

export default function App() {
  return (
    <>
      <MainPage />
      <UpdateToast />
    </>
  )
}
```

### 4. 更新提示去重（重要）

Service Worker 的 `updatefound` 和 `updated` 回调都可能触发更新通知，如果不加控制会导致**通知重复弹出**。

**解决方案**：使用 `updateAvailable` 标志做守卫，确保只通知一次。

#### React + Vite 写法

```typescript
// ... useEffect 内
const [show, setShow] = useState(false)
let updateAvailable = false  // 标志位，在组件外部声明

const handleUpdate = (reg: ServiceWorkerRegistration) => {
  reg.addEventListener('updatefound', () => {
    const newWorker = reg.installing
    if (!newWorker) return

    newWorker.addEventListener('statechange', () => {
      // 新 Worker 已安装且等待中，只通知一次
      if (newWorker.state === 'installed' && navigator.serviceWorker.controller) {
        if (!updateAvailable) {
          updateAvailable = true
          console.log('[PWA] 新版本可用')
          setShow(true)
        }
      }
    })
  })

  // updated 也会在某些情况下触发，也要拦截
  // 注意：Vite PWA 的 registerType: 'prompt' 模式下 updated 可能不触发，
  // 但其他框架（如 Vue CLI）可能同时触发 updatefound 和 updated，
  // 所以两侧都需要加守卫
}
```

#### Vue + Vue CLI 写法（registerServiceWorker.js）

```javascript
let swRegistration = null
let updateAvailable = false  // 去重标志

window.refreshApp = function() {
  if (swRegistration && swRegistration.waiting) {
    swRegistration.waiting.postMessage({ type: 'SKIP_WAITING' })
  }
}

register('/service-worker.js', {
  updatefound(registration) {
    const newWorker = registration.installing
    newWorker.addEventListener('statechange', () => {
      if (newWorker.state === 'installed' && navigator.serviceWorker.controller) {
        if (!updateAvailable) {
          updateAvailable = true
          window.dispatchEvent(new CustomEvent('pwa-update-available'))
        }
      }
    })
  },
  updated(registration) {
    // SW 更新完成也会触发，只通知一次
    if (!updateAvailable) {
      updateAvailable = true
      window.dispatchEvent(new CustomEvent('pwa-update-available'))
    }
  },
})
```

## 手动「强制检查页面是否有更新」（不依赖 SW 定时检查）

来源：onenav `src/lib/update-check.ts` + `src/components/UpdateCheckButton.tsx` + `src/lib/sw-register.ts`。
上面的自动检测足够日常的“新版本提示”，但有两个盲区：**用户想立刻确认线上是否已更新只能等 3 秒/5 分钟的轮询**；**SW 通道本身可能整体失效**（`sw.js` 404、返回 HTML、MIME 不是 JS、注册失败、浏览器禁用 SW、`update()` 超时/被 HTTP 缓存挡住），此时 `updatefound` 永不触发，页面毫无提示。因此额外做一个用户主动点击的检查按钮。

### 1. 双通道结论

| 通道 | 做法 | 作用 |
|------|------|------|
| 版本清单（主） | `fetch('<站点根>/version.json', { cache: 'no-store' })`，与编译进本包的 `version.json` 比对 `sha` / `buildTime` | 即使 SW 完全不可用也能判断“有新版本/已是最新” |
| SW（辅） | `getRegistration()` + `update()`，轮询 `reg.waiting` / `installed`；同时探测 `sw.js` 的 HTTP 状态与 MIME | 新 Worker 已下载时直接可用；故障时给出可诊断原因 |

结论优先级：

1. `reg.waiting` 或 `installing.state === 'installed' && controller` → `update-available`（后台已下载新版本）
2. 远端清单 `sha`/`buildTime` 与本地不同 → `update-available`
3. 远端清单相同 → `up-to-date`
4. 两者都拿不到 → `unknown`，**不要猜**，把远端错误、SW 错误、`sw.js` MIME 问题拼进 `message` 给用户看

两个通道的任何异常都只写进返回结构，**永远不 throw**——“检查更新”本身失败不应让用户看到崩溃。

### 2. 构建期产出 `version.json`（关键）

不要只用 Vite `define` 注入时间（进程启动时求值，构建缓存下时间会僵住）。用构建前脚本写一份带 git 信息的清单，既编译进包，也原样发到站点根：

```js
// scripts/generate-version.js（package.json: "build": "node scripts/generate-version.js && tsc -b && vite build"）
const sha = run('git rev-parse --short HEAD') || 'unknown'
const branch = run('git rev-parse --abbrev-ref HEAD') || 'unknown'
const tag = run('git describe --tags --exact-match 2>/dev/null') || ''
const payload = {
  version: tag || `${branch}-${sha}`,
  buildTime: new Date().toLocaleString('zh-CN', { timeZone: 'Asia/Shanghai', hour12: false }),
  sha, branch, tag,
}
writeFileSync(new URL('../src/version.json', import.meta.url), JSON.stringify(payload, null, 2) + '\n')
```

```ts
// vite.config.ts：把同一份文件发到 dist 根目录
function emitVersionManifest(): Plugin {
  return {
    name: 'emit-version-manifest',
    apply: 'build',
    generateBundle() {
      const src = path.resolve(__dirname, 'src/version.json')
      if (!fs.existsSync(src)) return
      this.emitFile({ type: 'asset', fileName: 'version.json', source: fs.readFileSync(src, 'utf8') })
    },
  }
}

VitePWA({
  injectManifest: {
    globPatterns: ['**/*.{js,css,html,ico,png,svg,json}'],
    globIgnores: ['version.json'], // 必须！否则 no-store 也会被预缓存挡住，永远读到旧清单
  },
})
```

### 3. 站点根推导（多页应用必做）

主页和 `apps/<id>/index.html` 必须读同一份根清单；否则独立应用页会去请求 `apps/<id>/version.json` 并误判“无法确认”。

```ts
export function resolveSiteRoot(loc?: { origin?: string; pathname?: string }): string {
  const l = loc ?? (typeof window !== 'undefined' ? window.location : undefined)
  if (!l || typeof l.pathname !== 'string') return './'
  const origin = l.origin || ''
  // /…/apps/<id>/ 或 /…/apps/<id>/index.html → 截到 apps 之前（含子目录部署前缀）
  const m = l.pathname.match(/\/apps\/[^/]+\/(?:index\.html?)?$/)
  if (m && m.index != null) {
    const dir = l.pathname.slice(0, m.index + 1) || '/'
    return origin ? `${origin}${dir}` : dir
  }
  const dir = l.pathname.replace(/[^/]*$/, '') || '/'
  return origin ? `${origin}${dir}` : dir
}
// /apps/golf/index.html → https://host/；/repo/apps/golf/index.html → https://host/repo/
```

独立应用页注册 SW 时也要指向根脚本：`registerServiceWorker('../../sw.js')`，并利用 sw.js 所在目录天然获得全站 scope。

### 4. 检查核心（简化版）

```ts
const remoteUrl = new URL('version.json', rootUrl).href
const res = await fetch(remoteUrl, {
  cache: 'no-store',                       // 真实走网络
  signal: AbortSignal.timeout(8000),       // 或 AbortController + setTimeout
  headers: { Accept: 'application/json' },
})
if (!res.ok) throw new Error(`HTTP ${res.status}`)
const remote = JSON.parse(await res.text())

// SW 通道：update() 加超时，再短暂轮询等待中的 Worker
const reg = (await container.getRegistration(rootUrl)) || (await container.getRegistration())
if (reg) {
  await Promise.race([reg.update(), sleep(10000)])
  const deadline = Date.now() + 4000
  while (Date.now() < deadline && !reg.waiting) { await sleep(250) }
}

// 探测 sw.js 本身：404 / 非 2xx / MIME 不含 javascript 都算坏通道
const bad = !(await fetch(new URL('sw.js', rootUrl).href, { cache: 'no-store' })).ok
```

### 5. 应用更新：两条路径

```ts
// 刷新就用原样 reload，不要往 URL 上追加 _u= 之类的参数（原因见下方「防缓存参数会把页面刷成 404」）
function reloadApp() {
  location.reload()
}

if (reg?.waiting) {
  reg.waiting.postMessage({ type: 'SKIP_WAITING' })   // 自定义 SW 必须监听，见前文
  await waitForControllerChange(3000)                 // 监听 controllerchange，带超时兜底
  reloadApp()
} else {
  // SW 异常/未注册时：注销所有注册 + 清空 Cache Storage，再重载
  await Promise.all(regs.map((r) => r.unregister()))
  await Promise.all((await caches.keys()).map((k) => caches.delete(k)))
  reloadApp()
}
```

#### 防缓存参数会把页面刷成 404

早期版本这里写的是 `url.searchParams.set('_u', Date.now().toString(36))` + `location.replace(...)`，想把旧 HTML 绕过去。在 `https://host/` 这种裸域静态托管上没问题，但在**带签名/按路径分发的部署**（例如生成式站点托管、网关按 path 精确匹配、URL 上挂着平台自己的 token 参数）上会直接翻车：平台不认识多出来的查询串（或者原来的签名参数被改写没了），就把整个 `/?_u=xxxx` 当成一个不存在的文件请求，返回它自家格式的错误体——用户看到的是

```json
{"code":"not_found","message":"File with such name does not exist.","status":404}
```

一页 JSON，不是应用。同类问题也会出现在 `version.json?t=<时间戳>`：静态文件地址带未知参数，一样被判非法路径。

结论：**绕缓存只靠 `fetch(..., { cache: 'no-store' })` 和 `location.reload()`**，永远不要伪造 URL 参数。HTML 靠 `Cache-Control` 重新校验本来就够；真要清缓存就清 Cache Storage / 注销 SW，别动地址栏。

修复落地（onenav，2026-12-05，提交 `c8a6b8c`）：把 `src/lib/update-check.ts` 里的 `reloadWithBuster()` 改成 `reloadApp()`（内部只有 `location.reload()`），两条路径（SKIP_WAITING / 注销 SW + 清缓存）都走它；单测同步改成断言 `reload` 被调用一次、`replace` 一次都没有。排查同类线上症状时，先看地址栏有没有多出 `?_u=` 这类参数——有的话就是还在跑旧实现。

### 6. 按钮 UI 状态机

`idle → checking → (available | latest | unknown) → applying → reload`

- 图标用 `CloudDownload` 而不是 `RefreshCw`，避免和旁边“刷新书签”按钮混淆；有新版本时右上角加小圆点
- 弹出气泡显示结论 + 本机 `sha/buildTime → 远端 sha`；`available` 时给「稍后 / 立即更新」
- `latest` 4 秒后自动收起，`unknown` 8 秒后收起（显示诊断原因），`checking/applying` 期间禁用点击
- 支持 `theme='light' | 'dark'`，主页与所有独立应用页共用同一个组件

### 7. 注册侧别忘了 `updateViaCache: 'none'`

GitHub Pages 默认缓存 `sw.js` 10 分钟，浏览器可能拿缓存脚本导致永远检测不到更新：

```ts
navigator.serviceWorker.register(swPath, { updateViaCache: 'none' })
```

React 挂载可能晚于 `load` 事件，注册时要先判断 `document.readyState === 'complete'`，否则会漏注册。

### 8. 回归测试要点

| 用例 | 断言 |
|------|------|
| 主页 `/`、`/index.html` | 站点根为 `https://host/` |
| `/apps/golf/index.html`、`/repo/apps/golf/index.html` | 分别回退到 `https://host/`、`https://host/repo/` |
| 无 SW + 远端 sha/buildTime 不同 | 仍返回 `update-available`（版本清单通道独立有效） |
| 远端清单不可达 + 已有 waiting Worker | 返回 `update-available`（SW 通道独立有效） |
| 两通道都失败 | 返回 `unknown` 且 `message` 含可诊断原因，不抛异常 |

## 踩坑记录

| 问题 | 原因 | 解决方案 |
|------|------|----------|
| 点击刷新无反应 | `generateSW` 不监听 `SKIP_WAITING` | 改用 `injectManifest` + 自定义 SW |
| 构建时间不变 | Vite define 在进程启动时求值 | 使用 `__APP_BUILD_TIME__` 全局变量 |
| SW 文件后缀不对 | `injectManifest` 输出 `.mjs` | 检查 `dist/sw.js` 是否存在，或配置 `filename: 'sw.ts'` |
| 更新提示不显示 | `registerType: 'autoUpdate'` | 改为 `'prompt'` 模式 |
| 通知重复弹出 | `updatefound` 和 `updated` 同时触发 | 两处都加 `updateAvailable` 标志守卫 |
| 手动检查一直「无法确认」 | 子页去取 `apps/<id>/version.json`（不存在） | `resolveSiteRoot` 对 `/apps/<id>/` 回退两级，主页与子页共用根清单 |
| `no-store` 仍读到旧 version.json | 清单被 Workbox 预缓存拦截 | `injectManifest.globIgnores: ['version.json']` |
| SW 失效时毫无提示 | 只监听 `updatefound`，sw.js 404/MIME 错/超时都不触发 | 加版本清单通道；检查按钮探测 sw.js 状态与 MIME 并输出诊断 |
| 点了更新仍是旧页面 | 没有 waiting Worker，旧 SW + Cache Storage 还在 | 注销全部注册 + 清空所有缓存后 `location.reload()` |
| 点更新后整页变成一段 404 JSON | `_u=` / `?t=` 防缓存参数被签名托管或路径网关判成非法路径 | 不伪造 URL 参数，只清缓存 + 原样 `reload()` |
| 线上更新了但检测不到（GitHub Pages） | `sw.js` 被 HTTP 缓存 10 分钟 | 注册时 `updateViaCache: 'none'` |

## 依赖安装

```bash
npm install vite-plugin-pwa workbox-precaching
```

## 验证方法

1. 构建项目：`npm run build`
2. 检查 `dist/sw.js` 是否包含 `self.addEventListener('message', ...)`
3. 部署后，修改代码重新部署
4. 打开页面，等待 3 秒，应看到"新版本可用"提示
5. 点击刷新，页面应加载新版本

手动检查按钮额外验证：

6. 确认 `dist/version.json` 存在，且 `dist/sw.js` 的预缓存清单里**没有** `version.json`
7. 打开主页与任一 `apps/<id>/index.html`，点云下载图标：都应显示“已是最新版本”且本机 sha 与远端一致
8. 改代码重新部署后再点：应显示“发现新版本 …”，点「立即更新」后页面换成新 sha
9. 临时把 `sw.js` 改名/返回 HTML 再点：版本清单通道仍应给出结论，`unknown` 时应显示 sw.js 不可用的原因
10. 在子目录部署（`/repo/`）下重复第 7 步，确认请求的仍是 `<站点根>/version.json`
11. 在带签名/路径分发的托管上点「立即更新」：地址栏不应多出任何查询参数，页面应正常进入应用路由而不是一段 JSON

## 相关 Skill

- [version-display](../version-display/skill.md) — 构建时注入版本号
