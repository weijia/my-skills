# Skill: 自动部署～无密码

> 将网页应用通过 WebDAV + GitHub Pages 自动发布，git push tag 即触发部署。

---

## 概述

本 skill 用于给前端项目配置**三通道自动部署**：

| 通道 | 目标 | 说明 |
|------|------|------|
| **WebDAV (版本目录)** | `online/{项目名}` | 按 tag 版本部署，保留历史版本 |
| **WebDAV (latest)** | `online/latest` | 始终指向最新版本，每次先清空再部署 |
| **GitHub Pages** | `gh-pages` 分支 | 部署到 GitHub Pages |

**触发条件**：推送 `v*` 格式的 tag（如 `v1.0.0`），或手动触发。

**关键约束**：项目部署在服务器子目录（非根目录），构建时必须设置正确的 `base path`，否则静态资源引用会 404。

---

## 前置条件

- 项目为前端静态站点（Vite / React / Vue 等）
- 已安装 `gh` CLI 并登录（`gh auth login`）
- 拥有 WebDAV 服务器账号

---

## 步骤一：复制 Workflow 模板

将本目录下的 [`templates/deploy.yml`](./templates/deploy.yml) 复制到目标项目的 `.github/workflows/deploy.yml`。

### 关于 base path 的说明

由于页面部署在子目录 `online/{项目名}/` 下（而非服务器根目录），构建产物中所有静态资源引用（JS、CSS、图片等）必须带上子目录前缀，否则浏览器会从根目录查找资源导致 404。

**不同框架的配置方式**：

| 框架 | 构建命令中的环境变量 | 或配置文件 |
|------|---------------------|-----------|
| **Vite** | `VITE_BASE=/项目名/ npm run build` | `vite.config.ts` → `base: '/项目名/'` |
| **Vue CLI** | `VUE_APP_BASE=/项目名/ npm run build` | `vue.config.js` → `publicPath: '/项目名/'` |
| **React (CRA)** | `PUBLIC_URL=/项目名/ npm run build` | `homepage: '/项目名/'` in package.json |
| **Nuxt 3** | `NUXT_APP_BASE_PATH=/项目名/ npm run build` | `nuxt.config.ts` → `app.baseURL: '/项目名/'` |
| **Next.js** | `NEXT_PUBLIC_BASE_PATH=/项目名/ npm run build` | `next.config.js` → `basePath: '/项目名'` |

---

## 步骤二：配置 GitHub Secrets

在仓库中设置 WebDAV 所需的 3 个 secret。

### Windows 命令（CMD）

```cmd
set PROJ=【项目名】
set USERNAME=weijia
set ROOT=%USERNAME%/%PROJ%
set WEBDAV_PASSWORD=【你的密码】
set WEBDAV_USERNAME=【你的用户名】
set WEBDAV_URL=https://miya.teracloud.jp/dav/

gh secret set WEBDAV_URL --repo %ROOT% --body %WEBDAV_URL%
gh secret set WEBDAV_USERNAME --repo %ROOT% --body %WEBDAV_USERNAME%
gh secret set WEBDAV_PASSWORD --repo %ROOT% --body %WEBDAV_PASSWORD%
```

### PowerShell

```powershell
$PROJ = "【项目名】"
$USERNAME = "weijia"
$ROOT = "$USERNAME/$PROJ"
$WEBDAV_PASSWORD = "【你的密码】"
$WEBDAV_USERNAME = "【你的用户名】"
$WEBDAV_URL = "https://miya.teracloud.jp/dav/"

gh secret set WEBDAV_URL --repo $ROOT --body $WEBDAV_URL
gh secret set WEBDAV_USERNAME --repo $ROOT --body $WEBDAV_USERNAME
gh secret set WEBDAV_PASSWORD --repo $ROOT --body $WEBDAV_PASSWORD
```

### Linux / macOS

```bash
PROJ="【项目名】"
USERNAME="weijia"
ROOT="${USERNAME}/${PROJ}"
WEBDAV_PASSWORD="【你的密码】"
WEBDAV_USERNAME="【你的用户名】"
WEBDAV_URL="https://miya.teracloud.jp/dav/"

gh secret set WEBDAV_URL --repo "$ROOT" --body "$WEBDAV_URL"
gh secret set WEBDAV_USERNAME --repo "$ROOT" --body "$WEBDAV_USERNAME"
gh secret set WEBDAV_PASSWORD --repo "$ROOT" --body "$WEBDAV_PASSWORD"
```

### Secrets 清单

| Secret 名称 | 值 | 说明 |
|-------------|-----|------|
| `WEBDAV_URL` | `https://miya.teracloud.jp/dav/` | WebDAV 服务器地址 |
| `WEBDAV_USERNAME` | 你的 WebDAV 用户名 | WebDAV 认证用户名 |
| `WEBDAV_PASSWORD` | 你的 WebDAV 密码 | WebDAV 认证密码 |

---

## 步骤三：启用 GitHub Pages

1. 进入仓库 → **Settings** → **Pages**
2. **Source** 选择 **GitHub Actions**
3. 保存

---

## 步骤四：触发部署

```bash
# 创建并推送 tag 即可触发自动部署
git tag v1.0.0
git push origin v1.0.0
```

或在 GitHub 仓库的 **Actions** 页面手动点击 **Run workflow**。

---

## 部署结果

部署成功后，站点可通过以下地址访问：

| 通道 | 地址 | 用途 |
|------|------|------|
| **WebDAV (版本)** | `https://miya.teracloud.jp/dav/online/{项目名}/` | 特定版本访问 |
| **WebDAV (latest)** | `https://miya.teracloud.jp/dav/online/latest/` | 始终访问最新版本 |
| **GitHub Pages** | `https://{用户名}.github.io/{项目名}/` | GitHub 托管 |

### WebDAV 目录结构

Action 的 `getUploadDirectory()` 函数根据当前 commit 是否有 git tag 自动决定子目录名：

| 条件 | 子目录名 | 说明 |
|------|---------|------|
| **当前 commit 有 git tag**（如 `v1.0.0`）| `release` | 固定目录，每次 tag 部署会**覆盖** |
| **当前 commit 无 git tag** | ISO 时间戳 | 如 `2026-06-06T02-30-00`，每次创建**新目录**保留历史 |
| **手动指定 `upload-directory`** | 自定义 | 通过参数覆盖上述规则 |

**最终目录结构示例：**

```
online/
└── my-app/                    ← webdav-root: online/my-app
    ├── release/               ← 有 git tag 时的部署目录（覆盖式）
    │   ├── index.html
    │   └── assets/
    ├── 2026-06-06T02-30-00/   ← 无 tag 时的部署目录（保留历史）
    │   ├── index.html
    │   └── assets/
    ├── 2026-06-05T10-15-30/   ← 更早的时间戳版本
    └── latest/                ← copy-to-latest 创建，始终最新
        ├── index.html
        └── assets/
```

### latest 目录说明

通过 `weijia/action-upload-webdav` 默认开启的 `copy-to-latest` 功能实现。Action 会自动：
1. 先清空 `online/{项目名}/latest/` 目录（如果存在）
2. 将最新构建的文件复制到 `latest/` 目录

这样 `latest/` 始终指向最新发布的版本，方便用户访问最新版而无需知道具体 tag。

### 版本自动清理

Action 会在每次上传前自动检查 `webdav-root` 下的版本目录数量，**超过 `keep-versions`（本模板设为 `10`，Action 内置默认是 `5`）时自动删除最旧的版本**。

- **参数**：`keep-versions: '10'`；设为 `0` 关闭清理
- **清理范围**：`webdav-root` 下的所有子目录（排除 `latest/`）
- **排序依据**：目录的创建时间（`creationdate`），无时间信息的排在最前（优先删除）
- **注意**：`release/` 目录也会被计入版本数量。
- 清理失败不会阻止上传流程

### GitHub Actions 产物留存（与 WebDAV 版本数无关）

WebDAV 上的版本目录由上面的 `keep-versions` 决定；GitHub 侧另有一套独立的留存规则，别混为一谈：

| 产物 | 默认留存 | 说明 |
| --- | --- | --- |
| `actions/upload-pages-artifact` | **1 天** | Pages 产物几分钟后就被 `deploy-pages` 消费，所以默认极短；**重跑一天前的 Pages job 会因 artifact 已过期而失败** |
| `actions/upload-artifact` | **90 天** | 公开仓库可调 1–90 天，私有仓库 1–400 天；可用 `retention-days` 单次覆盖 |

这两条只影响 Actions 页面上可下载的构建产物，**不影响线上站点**。要在 Pages workflow 里保留更久，需显式传 `retention-days`。


---

## 新项目快速配置清单

给新项目 `x` 配置自动部署的完整流程：

1. **复制 workflow** → 将 `templates/deploy.yml` 放入 `.github/workflows/`
2. **配置 base path** → 在构建配置中设置 `base: '/x/'`
3. **设置 secrets** → 运行步骤二的命令（替换 `PROJ=x`）
4. **启用 GitHub Pages** → Settings → Pages → Source: GitHub Actions
5. **推送 tag** → `git tag v1.0.0 && git push origin v1.0.0`

---

## 版本切换链接（可选）

当项目部署在子目录（如 `online/my-app/latest/`、`online/my-app/release/`）时，可添加页面底部切换链接，方便用户在版本间跳转。

### 何时需要

满足以下任一条件时建议添加：
- 项目同时维护稳定版和最新版
- 项目有开发版本（如日期目录 `20250525`）和正式版之分
- 用户需要在不同版本间对比或回退

### 前置条件

| 条件 | 说明 |
|------|------|
| **子目录部署** | 页面部署在子目录下，非服务器根目录 |
| **release 目录存在** | `release/` 目录已创建（稳定版存放位置） |

### release 目录创建

如果 `release/` 目录不存在，可在 GitHub Actions workflow 中添加创建步骤：

```yaml
# 在 Deploy to WebDAV job 中添加
- name: Create release directory
  run: |
    curl -X MKCOL -u "${{ secrets.WEBDAV_USERNAME }}:${{ secrets.WEBDAV_PASSWORD }}" \
      "${{ secrets.WEBDAV_URL }}online/${{ env.PROJECT_NAME }}/release/"
```

### 实现逻辑

从 `window.location.pathname` 提取当前版本目录名（路径最后一段），生成相对路径链接：

| 当前版本目录 | 显示文字 | 链接 |
|-------------|---------|------|
| `latest` | 切换到正式版 | `../release/index.html` |
| `release` | 切换到最新版 | `../latest/index.html` |
| 其他（如日期 `20250525`） | 切换到最新版 | `../latest/index.html` |

### 实现方式

根据前端框架选择对应的实现方式：

---

#### React

```tsx
// 在页面底部组件中添加
{(() => {
  const pathname = window.location.pathname.replace(/\/index\.html$/, '').replace(/\/$/, '')
  const segments = pathname.split('/').filter(Boolean)
  const currentDir = segments[segments.length - 1] || ''
  if (currentDir === 'latest') {
    return <a href="../release/index.html">切换到正式版</a>
  }
  if (currentDir === 'release' || /^\d{8}$/.test(currentDir)) {
    return <a href="../latest/index.html">切换到最新版</a>
  }
  return null
})()}
```

---

#### Svelte

创建 `VersionSwitch.svelte` 组件：

```svelte
<script>
  import { isChineseLocale } from './i18n-utils.js'

  $effect(() => {
    const pathname = window.location.pathname
      .replace(/\/index\.html$/, '').replace(/\/$/, '')
    const segments = pathname.split('/').filter(Boolean)
    const currentDir = segments[segments.length - 1] || ''
  })

  const switchLink = $derived(() => {
    if (currentDir === 'latest') {
      return { href: '../release/index.html', text: isChineseLocale() ? '切换到正式版' : 'Switch to Release' }
    }
    if (currentDir === 'release' || /^\d{8}$/.test(currentDir)) {
      return { href: '../latest/index.html', text: isChineseLocale() ? '切换到最新版' : 'Switch to Latest' }
    }
    return null
  })
</script>

{#if switchLink()}
  <div class="version-switch">
    <a href={switchLink().href}>{switchLink().text}</a>
  </div>
{/if}
```

然后在主组件中导入：
```svelte
import VersionSwitch from './VersionSwitch.svelte'
// ...
<VersionSwitch />
```

---

#### Vue

创建 `VersionSwitch.vue` 组件：

```vue
<template>
  <div v-if="switchLink" class="version-switch">
    <a :href="switchLink.href">{{ switchLink.text }}</a>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { isChineseLocale } from './i18n-utils.js'

const currentDir = computed(() => {
  const pathname = window.location.pathname
    .replace(/\/index\.html$/, '').replace(/\/$/, '')
  const segments = pathname.split('/').filter(Boolean)
  return segments[segments.length - 1] || ''
})

const switchLink = computed(() => {
  if (currentDir.value === 'latest') {
    return { href: '../release/index.html', text: isChineseLocale() ? '切换到正式版' : 'Switch to Release' }
  }
  if (currentDir.value === 'release' || /^\d{8}$/.test(currentDir.value)) {
    return { href: '../latest/index.html', text: isChineseLocale() ? '切换到最新版' : 'Switch to Latest' }
  }
  return null
})
</script>
```

---

#### 原生 HTML/JS（无需框架）

直接在 HTML 文件底部添加：

```html
<div id="version-switch"></div>
<script>
(function() {
  var pathname = window.location.pathname.replace(/\/index\.html$/, '').replace(/\/$/, '');
  var segments = pathname.split('/').filter(Boolean);
  var currentDir = segments[segments.length - 1] || '';
  var link = null;
  var text = null;

  if (currentDir === 'latest') {
    link = '../release/index.html';
    text = '切换到正式版';
  } else if (currentDir === 'release' || /^\d{8}$/.test(currentDir)) {
    link = '../latest/index.html';
    text = '切换到最新版';
  }

  if (link) {
    var el = document.getElementById('version-switch');
    el.innerHTML = '<a href="' + link + '">' + text + '</a>';
    el.style.cssText = 'position:fixed;bottom:8px;right:16px;z-index:1000;font-size:12px;';
  }
})();
</script>
```

### 样式参考

```css
.version-switch {
  position: fixed;
  bottom: 8px;
  right: 16px;
  z-index: 1000;
  font-size: 12px;
}

.version-switch a {
  color: #666;
  text-decoration: none;
  padding: 4px 8px;
  border-radius: 4px;
  background-color: rgba(255, 255, 255, 0.9);
  border: 1px solid #ddd;
}

.dark .version-switch a {
  color: #aaa;
  background-color: rgba(30, 30, 30, 0.9);
  border-color: #444;
}
```

### 关键点

- 使用**相对路径** `../` 而非绝对路径，因为项目部署在子目录下
- 从 pathname 最后一段提取版本目录名，与前面有多少层路径无关
- 日期格式（8位数字）自动识别为开发版本

---

## 注意事项

- WebDAV action 使用的是 `weijia/action-upload-webdav@master`，会将 `source-directory` 下的所有文件上传到 `webdav-root` 指定的路径
- `copy-to-latest` 默认开启，会自动将文件复制到与项目目录同级的 `latest/` 目录
- 版本自动清理由 `keep-versions` 控制（本模板 `10`，Action 默认 `5`，`0` 关闭），超出部分按创建时间从旧到新删除
- GitHub 侧 artifact 留存是另一套规则：Pages 产物默认 1 天、普通 `upload-artifact` 默认 90 天，见上文「GitHub Actions 产物留存」
- 如果项目使用 yarn 而非 npm，将 `npm ci` 改为 `yarn install --frozen-lockfile`，`npm run build` 改为 `yarn build`
- WebDAV 密码通过 GitHub Secrets 存储，不会暴露在代码或日志中
- 首次部署前请确保 WebDAV 服务器上 `online/` 目录已存在，否则可能需要手动创建
