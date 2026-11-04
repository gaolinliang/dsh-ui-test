param(
  [string]$Root,
  [string]$Project,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$kitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$src = Join-Path $kitRoot 'skills'
if (-not (Test-Path $src)) { throw "找不到 skills 目录：$src" }

if ($Project) {
  $target = Join-Path $Project '.dsh\skills'
} elseif ($Root) {
  $target = $Root
} else {
  $home_ = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }
  $target = Join-Path $home_ 'skills'
}

Write-Host "安装目标：$target"
New-Item -ItemType Directory -Force -Path $target | Out-Null

Get-ChildItem $src -Directory | ForEach-Object {
  $dest = Join-Path $target $_.Name
  if ((Test-Path $dest) -and -not $Force) {
    Write-Host ("已存在，跳过：{0}（用 -Force 覆盖）" -f $dest)
    return
  }
  if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
  Copy-Item $_.FullName $dest -Recurse -Force
  $skillFile = Join-Path $dest 'SKILL.md'
  if (Test-Path $skillFile) { Write-Host ("已安装：{0}" -f $dest) } else { Write-Host ("警告：{0} 缺少 SKILL.md" -f $dest) }
}

Write-Host ''
Write-Host '完成。DSH 会监听技能目录，新会话/下一步即可在技能目录看到 ui-test-desktop。'
Write-Host '验证：在任意会话里说「列出可用技能」，或直接说：'
Write-Host '  我要在 <应用> 测试 <功能>，测试 3 次（通道：投屏）'
Write-Host ''
Write-Host '前置要求：'
Write-Host '  - 投屏通道：adb（platform-tools 或 scrcpy 自带），设备已授权 USB 调试'
Write-Host '  - 本地应用通道：市场插件 dsh-computer-use-win'
