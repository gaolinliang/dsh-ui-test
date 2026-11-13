<#
.SYNOPSIS
  uitest.ps1 - UI 测试辅助脚本（投屏 / Android 通道，adb 驱动）

.DESCRIPTION
  为 DSH 技能 ui-test-desktop 提供低 token 的原语：
  定位（dump/find）、操作（tap/text/key/swipe）、留档（shot/step）、
  记录（result）与汇总（report）。

.EXAMPLE
  pwsh -NoProfile -File uitest.ps1 devices
  pwsh -NoProfile -File uitest.ps1 newrun -Case "DemoApp 冷启动" -Dir "E:\runs"
  pwsh -NoProfile -File uitest.ps1 find -Text DemoApp
  pwsh -NoProfile -File uitest.ps1 tap -Text DemoApp
  pwsh -NoProfile -File uitest.ps1 text -Value admin
  pwsh -NoProfile -File uitest.ps1 step -Dir "E:\runs\x" -Run 1 -Index 1
  pwsh -NoProfile -File uitest.ps1 report -Dir "E:\runs\x"
#>
[CmdletBinding()]
param(
  [Parameter(Position = 0)][string]$Command = 'help',
  [string]$Adb,
  [string]$Serial,
  [string]$Text,
  [string]$Desc,
  [string]$Class,
  [int]$X = -1,
  [int]$Y = -1,
  [string]$From,
  [string]$To,
  [int]$Ms = 300,
  [string]$Value,
  [string]$Keys,
  [string]$Package,
  [string]$Path,
  [string]$Dir,
  [string]$Title,
  [string]$Expect,
  [string]$Actual,
  [string]$Case,
  [string]$Channel = '投屏',
  [int]$Run = 1,
  [int]$Index = 0,
  [switch]$Ok,
  [switch]$Fail,
  [int]$WaitMs = 1200
)

$ErrorActionPreference = 'Stop'
$script:AdbPath = $null
$script:Serial = $Serial

function Write-Utf8NoBom([string]$Path, [string]$Content) {
  $enc = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path, $Content, $enc)
}

function Resolve-AdbPath {
  if ($script:AdbPath) { return $script:AdbPath }
  if ($Adb -and (Test-Path $Adb)) { $script:AdbPath = (Resolve-Path $Adb).Path; return $script:AdbPath }
  if ($env:ADB -and (Test-Path $env:ADB)) { $script:AdbPath = $env:ADB; return $script:AdbPath }
  $cmd = Get-Command adb -ErrorAction SilentlyContinue
  if ($cmd) { $script:AdbPath = $cmd.Source; return $script:AdbPath }
  $cands = @(
    "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
    "C:\platform-tools\adb.exe", "D:\platform-tools\adb.exe", "E:\platform-tools\adb.exe"
  )
  foreach ($c in $cands) { if (Test-Path $c) { $script:AdbPath = $c; return $c } }
  foreach ($root in @('C:\', 'D:\', 'E:\')) {
    $hit = Get-ChildItem $root -Directory -Depth 2 -Filter 'scrcpy*' -ErrorAction SilentlyContinue |
      ForEach-Object { Join-Path $_.FullName 'adb.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($hit) { $script:AdbPath = $hit; return $hit }
  }
  throw "找不到 adb.exe。请用 -Adb <路径> 指定，或把 platform-tools 加入 PATH。"
}

function Invoke-Adb {
  param([string[]]$AdbArgs)
  $adb = Resolve-AdbPath
  $base = @()
  if ($script:Serial) { $base = @('-s', $script:Serial) }
  # adb 把 pull 进度写到 stderr；PS 5.1 在 EAP=Stop 下会把它当成致命错误，这里显式降级。
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { & $adb @base @AdbArgs 2>$null } finally { $ErrorActionPreference = $prev }
}

function Get-Devices {
  $out = Invoke-Adb @('devices')
  $out | Where-Object { $_ -match '^\S+\s+device$' } | ForEach-Object { ($_ -split '\s+')[0] }
}

function Get-UiXml {
  Invoke-Adb @('shell', 'uiautomator', 'dump', '/sdcard/_uitest.xml') | Out-Null
  $tmp = Join-Path ([System.IO.Path]::GetTempPath()) '_uitest.xml'
  Invoke-Adb @('pull', '/sdcard/_uitest.xml', $tmp) | Out-Null
  if (-not (Test-Path $tmp)) { throw 'uiautomator dump 失败（应用可能为安全窗口/正在动画）' }
  return Get-Content $tmp -Raw -Encoding UTF8
}

function Get-Nodes {
  param([string]$Xml)
  foreach ($m in [regex]::Matches($Xml, '<node[^>]*/>')) {
    $s = $m.Value
    [pscustomobject]@{
      text      = [regex]::Match($s, 'text="([^"]*)"').Groups[1].Value
      desc      = [regex]::Match($s, 'content-desc="([^"]*)"').Groups[1].Value
      cls       = [regex]::Match($s, 'class="([^"]*)"').Groups[1].Value
      bounds    = [regex]::Match($s, 'bounds="([^"]*)"').Groups[1].Value
      clickable = [regex]::Match($s, 'clickable="([^"]*)"').Groups[1].Value
      password  = [regex]::Match($s, 'password="([^"]*)"').Groups[1].Value
      focused   = [regex]::Match($s, 'focused="([^"]*)"').Groups[1].Value
    }
  }
}

function Get-Center {
  param([string]$Bounds)
  $m = [regex]::Match($Bounds, '\[(\d+),(\d+)\]\[(\d+),(\d+)\]')
  if (-not $m.Success) { return $null }
  $cx = [int]((([int]$m.Groups[1].Value) + ([int]$m.Groups[3].Value)) / 2)
  $cy = [int]((([int]$m.Groups[2].Value) + ([int]$m.Groups[4].Value)) / 2)
  return "$cx,$cy"
}

function Find-Target {
  param([string]$Xml)
  $all = Get-Nodes $Xml
  $hits = @()
  foreach ($n in $all) {
    $okText = (-not $Text) -or ($n.text -and $n.text -eq $Text) -or ($n.text -and $n.text -like "*$Text*")
    $okDesc = (-not $Desc) -or ($n.desc -and $n.desc -like "*$Desc*")
    $okClass = (-not $Class) -or ($n.cls -like "*$Class*")
    if ($okText -and $okDesc -and $okClass) { $hits += $n }
  }
  return $hits
}

function Send-TextValue {
  param([string]$T)
  $escaped = $T -replace ' ', '%s'
  $escaped = $escaped -replace '([&<>|;()$])', '\$1'
  Invoke-Adb @('shell', 'input', 'text', $escaped) | Out-Null
}

function Save-Shot {
  param([string]$Dest)
  Invoke-Adb @('shell', 'screencap', '-p', '/sdcard/_uitest.png') | Out-Null
  $parent = Split-Path $Dest -Parent
  if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
  Invoke-Adb @('pull', '/sdcard/_uitest.png', $Dest) | Out-Null
  if (-not (Test-Path $Dest)) { throw "截图保存失败: $Dest" }
}

function Get-Foreground {
  $line = (Invoke-Adb @('shell', 'dumpsys', 'window') | Select-String -Pattern 'mCurrentFocusedWindow' | Select-Object -First 1)
  if (-not $line) { return '' }
  return ($line.Line -replace '.*mCurrentFocusedWindow\s*=\s*', '').Trim()
}

function Get-ImeShown {
  $line = (Invoke-Adb @('shell', 'dumpsys', 'input_method') | Select-String -Pattern 'mInputShown' | Select-Object -First 1)
  return ($line -and $line.Line -match 'mInputShown=true')
}

function Ensure-Dir {
  if (-not $Dir) { throw '缺少 -Dir（归档目录）' }
  if (-not (Test-Path $Dir)) { New-Item -ItemType Directory -Force -Path $Dir | Out-Null }
}

function Get-Slug {
  param([string]$S)
  $t = $S -replace '[\\/:*?"<>|\s]+', '-'
  $t = $t.Trim('-')
  if ($t.Length -gt 32) { $t = $t.Substring(0, 32) }
  if (-not $t) { $t = 'run' }
  return $t
}

switch ($Command.ToLower()) {
  'devices' {
    $d = Get-Devices
    if (-not $d) { Write-Host 'NO_DEVICE'; exit 2 }
    $d | ForEach-Object { Write-Host $_ }
  }

  'newrun' {
    if (-not $Case) { throw '缺少 -Case（用例名称）' }
    $parent = if ($Dir) { $Dir } else { Join-Path (Get-Location) 'ui-test-runs' }
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $target = Join-Path $parent ("{0}-{1}" -f $stamp, (Get-Slug $Case))
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    # 只有投屏通道才解析 adb；Web / 本地应用通道不应因为没有 adb 而无法建归档。
    $adbPath = $null
    $serials = $null
    if ($Channel -eq '投屏') {
      $adbPath = (Resolve-AdbPath)
      $serials = ((Get-Devices) -join ',')
    }
    $meta = [ordered]@{
      case = $Case; channel = $Channel; created = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
      adb = $adbPath; serial = $serials
    }
    Write-Utf8NoBom (Join-Path $target 'meta.json') ($meta | ConvertTo-Json)
    # 用 Write-Output 而非 Write-Host，这样调用方可以 $dir = & uitest.ps1 newrun ... 直接捕获路径。
    Write-Output $target
  }

  'state' {
    $fg = Get-Foreground
    $ime = Get-ImeShown
    Write-Host ("foreground=" + $fg)
    Write-Host ("imeShown=" + $ime)
    if (-not $Fail) {
      $xml = Get-UiXml
      $i = 0
      foreach ($n in (Get-Nodes $xml | Where-Object { $_.cls -like '*EditText*' })) {
        $i++
        Write-Host ("field{0} password={1} focused={2} bounds={3}" -f $i, $n.password, $n.focused, $n.bounds)
      }
    }
  }

  'find' {
    if (-not ($Text -or $Desc -or $Class)) { throw 'find 需要 -Text / -Desc / -Class 之一' }
    $xml = Get-UiXml
    $hits = Find-Target $xml
    if (-not $hits) { Write-Host 'NOT_FOUND'; exit 3 }
    $i = 0
    foreach ($h in ($hits | Select-Object -First 8)) {
      $i++
      Write-Host ("[{0}] cls={1} text='{2}' desc='{3}' clickable={4} bounds={5} center={6}" -f `
          $i, $h.cls, $h.text, $h.desc, $h.clickable, $h.bounds, (Get-Center $h.bounds))
    }
  }

  'tap' {
    if ($X -ge 0 -and $Y -ge 0) {
      Invoke-Adb @('shell', 'input', 'tap', "$X", "$Y") | Out-Null
      Write-Host "TAPPED $X,$Y"
      break
    }
    if (-not ($Text -or $Desc)) { throw 'tap 需要 -X/-Y 或 -Text/-Desc' }
    $xml = Get-UiXml
    $hits = Find-Target $xml
    if (-not $hits) { Write-Host 'NOT_FOUND'; exit 3 }
    $c = Get-Center $hits[0].bounds
    if (-not $c) { Write-Host 'NO_BOUNDS'; exit 4 }
    $cx, $cy = $c -split ','
    Invoke-Adb @('shell', 'input', 'tap', $cx, $cy) | Out-Null
    Write-Host ("TAPPED {0} (target text='{1}' desc='{2}')" -f $c, $hits[0].text, $hits[0].desc)
  }

  'text' {
    if ($null -eq $Value) { throw '缺少 -Value' }
    Send-TextValue $Value
    Write-Host ("TEXT_SENT len=" + $Value.Length)
  }

  'key' {
    if (-not $Keys) { throw '缺少 -Keys（如 61=TAB, 123=MOVE_END, 67=DEL, 4=BACK, 3=HOME）' }
    $codes = $Keys -split ','
    Invoke-Adb (@('shell', 'input', 'keyevent') + $codes) | Out-Null
    Write-Host "KEY_SENT $Keys"
  }

  'swipe' {
    if (-not ($From -and $To)) { throw 'swipe 需要 -From "x,y" -To "x,y"' }
    $f = $From -split ','; $t = $To -split ','
    Invoke-Adb @('shell', 'input', 'swipe', $f[0], $f[1], $t[0], $t[1], "$Ms") | Out-Null
    Write-Host ("SWIPED {0} -> {1} ({2}ms)" -f $From, $To, $Ms)
  }

  'shot' {
    if (-not $Path) { throw 'shot 需要 -Path' }
    Save-Shot $Path
    Write-Host ("SHOT " + $Path)
  }

  'step' {
    Ensure-Dir
    $dest = Join-Path $Dir ("{0}-step{1}.png" -f $Run, $Index)
    if ($Channel -eq '本地应用') {
      if (-not $Path) { throw '本地应用通道的 step 需要 -Path <截图 png>：用 computer-use screenshot 截图后，再用 step 归档为 N-stepi.png' }
      if (-not (Test-Path $Path)) { throw "截图文件不存在: $Path" }
      Copy-Item $Path $dest -Force
      Write-Output $dest
      break
    }
    Save-Shot $dest
    Write-Output $dest
  }

  'home' { Invoke-Adb @('shell', 'input', 'keyevent', '3') | Out-Null; Write-Host 'HOME' }

  'stop' {
    if (-not $Package) { throw 'stop 需要 -Package（如 com.example.demo）' }
    Invoke-Adb @('shell', 'am', 'force-stop', $Package) | Out-Null
    Start-Sleep -Milliseconds 300
    Invoke-Adb @('shell', 'input', 'keyevent', '3') | Out-Null
    $pidLeft = (Invoke-Adb @('shell', 'pidof', $Package) | Out-String).Trim()
    if ($pidLeft) { Write-Host "STOP_FAILED pid=$pidLeft"; exit 5 }
    Write-Host 'STOPPED'
  }

  'wait' {
    Start-Sleep -Milliseconds $WaitMs
    Write-Host "WAITED ${WaitMs}ms"
  }

  'result' {
    Ensure-Dir
    $okValue = $false
    if ($Ok) { $okValue = $true }
    if ($Fail) { $okValue = $false }
    $rec = [ordered]@{
      ts = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); run = $Run; step = $Index
      title = $Title; expect = $Expect; actual = $Actual; ok = $okValue
      shot = ("{0}-step{1}.png" -f $Run, $Index)
    }
    $line = ($rec | ConvertTo-Json -Compress)
    Add-Content -Path (Join-Path $Dir 'results.jsonl') -Value $line -Encoding UTF8
    Write-Host ("RECORDED run={0} step={1} ok={2}" -f $Run, $Index, $okValue)
  }

  'report' {
    Ensure-Dir
    $jsonl = Join-Path $Dir 'results.jsonl'
    if (-not (Test-Path $jsonl)) { throw "没有 results.jsonl：$jsonl" }
    $recs = Get-Content $jsonl -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json }
    $metaPath = Join-Path $Dir 'meta.json'
    $meta = if (Test-Path $metaPath) { Get-Content $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }

    # 单轮时 Group-Object 返回单个 GroupInfo（其 .Count 是组内条目数），必须先包成数组，
    # 否则会把"步骤数"当成"轮数"，算出 1/5 = 20% 这种错误成功率。
    $runs = @($recs | Group-Object { $_.run } | Sort-Object { [int]$_.Name })
    $totalRuns = $runs.Count
    $passedRuns = 0
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("# 测试记录：" + $(if ($meta) { $meta.case } else { $Case }))
    [void]$sb.AppendLine('')
    if ($meta) {
      [void]$sb.AppendLine(("- 通道：{0}" -f $meta.channel))
      [void]$sb.AppendLine(("- 设备：{0}" -f $meta.serial))
      [void]$sb.AppendLine(("- 开始时间：{0}" -f $meta.created))
      [void]$sb.AppendLine(("- 计划次数：{0}" -f $totalRuns))
      [void]$sb.AppendLine('')
    }
    $failNotes = @()
    foreach ($g in $runs) {
      $rows = $g.Group | Sort-Object { [int]$_.step }
      $runOk = ($rows | Where-Object { -not $_.ok }).Count -eq 0
      if ($runOk) { $passedRuns++ }
      [void]$sb.AppendLine(("## 第 {0} 次测试 — {1}" -f $g.Name, $(if ($runOk) { '✅ 通过' } else { '❌ 失败' })))
      [void]$sb.AppendLine('')
      [void]$sb.AppendLine('| 步骤 | 操作/标题 | 预期 | 实际 | 判定 | 截图 |')
      [void]$sb.AppendLine('|---|---|---|---|---|---|')
      foreach ($r in $rows) {
        $mark = if ($r.ok) { '✅' } else { '❌' }
        [void]$sb.AppendLine(("| {0} | {1} | {2} | {3} | {4} | {5} |" -f $r.step, $r.title, $r.expect, $r.actual, $mark, $r.shot))
        if (-not $r.ok) { $failNotes += ("第 {0} 次 步骤 {1}：{2}（预期：{3}；实际：{4}）" -f $r.run, $r.step, $r.title, $r.expect, $r.actual) }
      }
      [void]$sb.AppendLine('')
    }
    if ($failNotes.Count -gt 0) {
      [void]$sb.AppendLine('## 失败原因')
      [void]$sb.AppendLine('')
      foreach ($f in $failNotes) { [void]$sb.AppendLine("- " + $f) }
      [void]$sb.AppendLine('')
    }
    $rate = if ($totalRuns -gt 0) { [math]::Round(100.0 * $passedRuns / $totalRuns, 1) } else { 0 }
    [void]$sb.AppendLine('## 成功率')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(("**{0}/{1} = {2}%**" -f $passedRuns, $totalRuns, $rate))
    $out = Join-Path $Dir 'record.md'
    Write-Utf8NoBom $out $sb.ToString()
    Write-Host $out
    Write-Host ("SUCCESS_RATE {0}/{1} = {2}%" -f $passedRuns, $totalRuns, $rate)
  }

  default {
    @'
用法：
  uitest.ps1 devices                               列出在线设备
  uitest.ps1 newrun -Case "名称" [-Dir 父目录]      创建归档目录
  uitest.ps1 state                                 前台应用 / 输入法 / 输入框
  uitest.ps1 find -Text X | -Desc Y | -Class Z     定位控件（输出 bounds+center）
  uitest.ps1 tap -Text X | -Desc Y | -X n -Y n     点击
  uitest.ps1 text -Value "abc"                     输入文本
  uitest.ps1 key -Keys 61,123,67                   按键
  uitest.ps1 swipe -From "x,y" -To "x,y" [-Ms 300] 滑动
  uitest.ps1 step -Dir D -Run N -Index i           截图 N-stepi.png
  uitest.ps1 home | stop -Package p                回桌面 / 退出应用
  uitest.ps1 wait [-WaitMs 1200]                   等待
  uitest.ps1 result -Dir D -Run N -Index i -Title .. -Expect .. -Actual .. -Ok|-Fail
  uitest.ps1 report -Dir D                         生成 record.md + 成功率

公共参数：-Adb <adb.exe> -Serial <设备序列号>
'@ | Write-Host
  }
}
