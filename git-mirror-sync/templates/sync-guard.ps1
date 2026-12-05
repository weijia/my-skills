# 同步守卫：先拉后推 + 远端降级 + 对端头校验
#
# 用法（pwsh 7 或 Windows PowerShell 5.1 均可）：
#   .\sync-guard.ps1                      只拉：先 origin，失败自动降级到镜像
#   .\sync-guard.ps1 -Push               拉完再推（先 origin，失败降级到镜像）
#   .\sync-guard.ps1 -Push -Repo C:\codes\foo -Branch main
#
# 退出码：0 = 两端已对齐；1 = 有远端未验证通过，需要人工介入

param(
    [string]$Repo = ".",
    [string]$Origin = "origin",
    [string]$Mirror = "weijia",
    [string]$Branch = "main",
    [switch]$Push
)

$ErrorActionPreference = "Stop"
$env:GIT_TERMINAL_PROMPT = "0"   # 绝不交互式等待口令

function RunGit {
    param([string[]]$GitArgs)
    $out = & git -C $Repo @GitArgs 2>&1
    $code = $LASTEXITCODE
    $text = ($out | Out-String).Trim()
    return [pscustomobject]@{ Code = $code; Text = $text }
}

function Get-Head {
    param([string]$Remote, [string]$Ref)
    $r = RunGit @("ls-remote", "--heads", $Remote, $Ref)
    if ($r.Code -ne 0) { return "" }
    foreach ($line in ($r.Text -split "\r?\n")) {
        if ($line -match ("\s" + [regex]::Escape($Ref) + "$")) {
            return ($line -split "\s+")[0]
        }
    }
    return ""
}

function Wait-Head {
    param([string]$Remote, [string]$Ref, [string]$Want, [int]$TimeoutSec = 120)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if ((Get-Head $Remote $Ref) -eq $Want) { return $true }
        Start-Sleep -Seconds 15
    }
    return $false
}

# --- 1. 拉取 -------------------------------------------------------------
$pullFrom = $Origin
$r = RunGit @("fetch", $Origin, "--prune")
if ($r.Code -ne 0) {
    Write-Host "[warn] fetch $Origin 失败，降级到镜像 $Mirror" -ForegroundColor Yellow
    Write-Host ("       " + (($r.Text -split "\r?\n")[-1]))
    $pullFrom = $Mirror
    $r = RunGit @("fetch", $Mirror, "--prune")
    if ($r.Code -ne 0) {
        Write-Host "[error] 两个远端都拉不动，停止。" -ForegroundColor Red
        Write-Host $r.Text
        exit 1
    }
}

$r = RunGit @("pull", "--rebase", $pullFrom, $Branch)
if ($r.Code -ne 0) {
    Write-Host "[error] pull --rebase 失败（可能有冲突或未提交改动）：" -ForegroundColor Red
    Write-Host $r.Text
    exit 1
}
Write-Host "[ok] 已从 $pullFrom 更新到最新" -ForegroundColor Green

# --- 2. 推送 -------------------------------------------------------------
if (-not $Push) { exit 0 }

$head = (RunGit @("rev-parse", "HEAD")).Text
$refspec = $Branch + ":" + $Branch
$pushed = $false

$r = RunGit @("push", $Origin, $refspec)
if ($r.Code -eq 0) {
    Write-Host "[ok] 已推送到 $Origin" -ForegroundColor Green
    $pushed = $true
} else {
    Write-Host "[warn] 推送 $Origin 失败，尝试镜像 $Mirror" -ForegroundColor Yellow
    $r = RunGit @("push", $Mirror, $refspec)
    if ($r.Code -eq 0) {
        Write-Host "[ok] 已推送到镜像 $Mirror（GitHub 状态未确认）" -ForegroundColor Yellow
        $pushed = $true
    }
}

if (-not $pushed) {
    Write-Host "[error] 两个远端都推不动，改动只在本地。" -ForegroundColor Red
    Write-Host $r.Text
    exit 1
}

# --- 3. 校验两端是否收敛到同一个头 --------------------------------------
$okAll = $true
foreach ($remote in @($Origin, $Mirror)) {
    if (Wait-Head $remote $Branch $head 120) {
        Write-Host ("[ok] " + $remote + " 已对齐 " + $head.Substring(0, 7)) -ForegroundColor Green
    } else {
        Write-Host ("[warn] " + $remote + " 未在 120 秒内对齐（镜像是异步的，稍后复查）") -ForegroundColor Yellow
        $okAll = $false
    }
}

if (-not $okAll) { exit 1 }
exit 0