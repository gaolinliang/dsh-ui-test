param(
  [string]$Root,
  [string]$Project,
  [string]$Name = 'ui-test-desktop'
)

$ErrorActionPreference = 'Stop'
if ($Project) {
  $target = Join-Path $Project '.dsh\skills'
} elseif ($Root) {
  $target = $Root
} else {
  $home_ = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }
  $target = Join-Path $home_ 'skills'
}

$dest = Join-Path $target $Name
if (Test-Path $dest) {
  Remove-Item $dest -Recurse -Force
  Write-Host "已卸载：$dest"
} else {
  Write-Host "未找到：$dest"
}
