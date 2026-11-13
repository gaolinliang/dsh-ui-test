param(
  [string]$RepoRoot,
  [string]$SkillsRoot,
  [ValidateSet('Skill','Root')][string]$Mode = 'Skill',
  [string]$Name = 'ui-test-desktop'
)

# 开发用：把仓库里的技能目录"链接"进 DSH 技能根，改仓库即生效（无需复制/无需重启）。
#   -Mode Skill : 只链接一个技能（安全，推荐）
#   -Mode Root  : 把整个 <repo>/skills 作为 DSH 全局技能根（仓库新增技能自动出现，
#                 但该技能根会被仓库独占）

$ErrorActionPreference = 'Stop'
$kitRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $RepoRoot) { $RepoRoot = $kitRoot }
$src = Join-Path $RepoRoot 'skills'
if (-not (Test-Path $src)) { throw "找不到 skills 目录：$src" }

if (-not $SkillsRoot) {
  $home_ = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }
  $SkillsRoot = Join-Path $home_ 'skills'
}
New-Item -ItemType Directory -Force -Path $SkillsRoot | Out-Null

function New-Junction([string]$Link, [string]$Target) {
  if (Test-Path $Link) {
    $item = Get-Item $Link -Force
    if ($item.LinkType) {
      cmd /c rmdir "$Link" | Out-Null
    } else {
      throw "目标已存在且不是链接，请先手动处理：$Link"
    }
  }
  $out = cmd /c mklink /J "$Link" "$Target" 2>&1
  if ($LASTEXITCODE -ne 0) { throw "创建联接失败：$out" }
  Write-Host ("已链接：{0}  ->  {1}" -f $Link, $Target)
}

if ($Mode -eq 'Root') {
  # 整个技能根指向仓库：需要先移除空目录
  if (Test-Path $SkillsRoot) {
    $children = Get-ChildItem $SkillsRoot -Force -ErrorAction SilentlyContinue
    $item = Get-Item $SkillsRoot -Force
    if ($item.LinkType) {
      Write-Host "技能根本身已是链接：$SkillsRoot -> $($item.Target)"
      cmd /c rmdir "$SkillsRoot" | Out-Null
    } elseif ($children) {
      throw "技能根非空，无法整体链接。请先备份：$SkillsRoot"
    } else {
      Remove-Item $SkillsRoot -Force
    }
  }
  New-Junction $SkillsRoot $src
} else {
  Get-ChildItem $src -Directory | ForEach-Object {
    New-Junction (Join-Path $SkillsRoot $_.Name) $_.FullName
  }
}

Write-Host ''
Write-Host '完成。DSH 会监听技能根：仓库里改技能正文/脚本立即生效，'
Write-Host '新增技能或改 frontmatter 也会触发目录刷新（无需重启）。'
