---
name: git-mirror-sync
description: GitHub 为主仓库、Gitee 为镜像时的同步与排障纪律。当任务涉及"提交代码 / 推送代码 / 拉取最新 / 跨机器开发 / GitHub 推不动 / Gitee 镜像不同步 / 远端版本不一致"，或出现 `Recv failure: Connection was reset`、`Failed to connect to github.com port 443`、镜像仓库落后于本地、两个账号一个能拉一个能推这类问题时，必须使用本 skill。核心是三件事：先拉后推、判断镜像方向靠实测而不是猜、以及 GitHub 不可达时用 Gitee 镜像兜底并把 GitHub 状态标注为未确认。
---

# GitHub / Gitee 镜像同步

> 起因：在一台机器上给 `zip-browser` 做改动，`git fetch origin` 报 `Recv failure: Connection was reset`，
> 于是判断"GitHub 不可达、镜像落后"，直接把本地提交推到了 Gitee 镜像。
> 结果 Gitee 网页上的「强制同步」一按，镜像跳到 GitHub 头 —— **GitHub 比本地新 24 个提交**，
> 也就是说本地一直在旧基线上开发，镜像并没有落后。
> 另外还踩了两个坑：镜像方向靠猜猜错（以为双向，其实只有 Push）、以及跨主机状态没及时推送导致别的机器重复开工。

## 核心原则

1. **一次失败不等于不可达。** 同一台机器上「浏览器能打开 github.com，但 `git ls-remote` 报 reset」是常态，属链路抖动。失败后先复测，别急着判定封网。
2. **镜像方向不靠猜，靠实测。** 页面上的按钮、文档里的描述都不算证据，用空提交 + 轮询对端头 3 分钟就能定性。
3. **先拉后推。** 任何进入目标仓库干活的动作用前先 `fetch`，否则会在旧基线上工作，冲突和返工都从这里来。
4. **不假装成功。** 没验证对端头的 push，等于没推。远端不通时如实记录报错原文，并在任务/PR 描述里标注"GitHub 状态未确认"。

## 远端布局（先画出这张表再动手）

| 名称 | 地址 | 角色 |
| --- | --- | --- |
| `origin` | `github.com/<owner>/<repo>.git` | 权威仓库 |
| `weijia`（建议命名 `<平台>-<账号>`） | `gitee.com/<account>/<repo>.git` | 镜像仓库，双向同步时上下行都走它 |
| `gitee` | 另一 Gitee 账号下的导入仓库 | 仅备用，镜像管理页通常是空的，**不要拿它判断镜像状态** |

凭据不要交给 credential helper：Gitee 两个账号同域，helper 无法区分。**直接把账号口令写进各自 remote URL**：

```powershell
git remote add weijia https://<user>:<token-or-password>@gitee.com/<account>/<repo>.git
git remote set-url origin https://<user>:<github-token>@github.com/<owner>/<repo>.git
```

代价是 `.git/config` 里明文存口令；私有仓库无更好选择时这是可接受的权衡，但仓库导出/打包时要记得排除。

## 硬性纪律

### D1：开工先拉，拉不到再降级

```powershell
git fetch origin; if ($LASTEXITCODE -ne 0) { git fetch weijia }
git pull --rebase            # 已提交本地改动时用 rebase，别用 merge 制造交叉历史
```

脏工作区时先 `git stash -u`，更新到新头后再 `git stash pop`，冲突逐个人工合并并**重跑测试**。

### D2：推完必须校验对端头

```powershell
git push weijia main
git ls-remote --heads weijia main   # 必须等于 git rev-parse HEAD
```

镜像同步有延迟（实测 15 秒到 45 秒），校验时带轮询，别只看 push 命令的返回码。

### D3：镜像方向用空提交探针实测

```powershell
git commit --allow-empty -m "chore: 验证镜像方向"
git push origin main                      # 测下行：GitHub → Gitee 会不会自动跟进
git ls-remote --heads weijia main         # 20 秒一轮，最多 3 分钟；不变 = 没有自动 Pull
git push weijia main                      # 测上行：Gitee → GitHub
git ls-remote --heads origin main         # 出现同一提交号 = Push 镜像生效
```

结论写进仓库文档（`docs/git-mirrors.md` 之类），下次不用再试。

## 降级决策树（GitHub 不通时）

1. `git ls-remote --heads https://github.com/<owner>/<repo>.git` 复测一次；通了就走正常流程。
2. 仍不通 → 打开镜像仓库网页（`https://gitee.com/<account>/<repo>`），标题下有 `点击从 https://github.com/... 强制同步` 就点它 —— 这是**手动 Pull**，能让 Gitee 拿到 GitHub 侧的新提交，且是唯一能拿到 GitHub 私有历史的手动入口。
   - 同步是**覆盖式**的：Gitee 上本地独有的提交会被抹掉（本地有副本，可重新 push）。
   - 顺序必须记住：**先网页同步拿 GitHub 最新 → 再在最新基线上提交 → 最后才 push**。反过来先 push 会被同步覆盖。
3. 想一劳永逸：在镜像仓库「管理 → 仓库镜像管理 → 添加镜像」里配 `Pull`（GitHub→Gitee）与 `Push`（Gitee→GitHub）两条，即官方说的双向镜像。前置条件是 Gitee 帐号绑定 GitHub 帐号并填私人令牌（`repo`；勾自动同步还需 `admin:repo_hook`）。
4. 两边提交互不对应（分叉/本地缺对象）→ 停止自动处理，记录后交人工确认，别硬推。

## 双向镜像的时间窗规则

双向镜像会把错误也对等地复制。规则来自 Gitee 官方说明，实测同样成立：

- 同一时段**不要**既推 GitHub 又推 Gitee；
- 两边提交间隔尽量大于 30 分钟；
- 一旦两边各自产生分叉提交，先停手人工对齐，不要指望镜像帮你合并。

## 排查清单

| 现象 | 优先怀疑 | 动作 |
| --- | --- | --- |
| `Recv failure: Connection was reset` / 443 超时 | 链路抖动，不是封网 | 复测 `ls-remote`；浏览器能否打开同一 URL 作为对照 |
| 镜像仓库头 &lt; 本地头 | 没有自动 Pull | 网页点「强制同步」拿最新，再重新快进 |
| push 报 `non-fast-forward` | 本地基于旧头 | 先 fetch + rebase，别 force |
| 两个账号一个能拉一个能推 | 凭据只在某一个 remote 上 | 给每个 remote 单独写 URL 凭据 |
| 网页显示"请先添加镜像" | 这个仓库不是镜像仓库 | 换到真正的镜像仓库地址，别在此判断方向 |
| 别的机器看不到任务状态 | 状态没及时提交推送 | 领取/结束时各推一次，其他机器才知道 |

## 交付检查

- [ ] 开工前 fetch + pull 过（拉了没有，拉的是哪个远端）
- [ ] 提交信息用中文、写清任务编号与这一步在做什么
- [ ] push 后用 `ls-remote` 校验过对端头
- [ ] 远端不可达时，把报错原文与"GitHub 状态未确认"写进任务文件
- [ ] 镜像方向结论已落到仓库文档，不是只存在于对话里