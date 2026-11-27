# 本地应用通道实验：PrintWindow 截图 + SetForegroundWindow + SendInput 点击
# 用法: powershell -File local-leg.ps1 -Hwnd <hwnd> -X <screenX> -Y <screenY> -OutDir <dir> -Tag <name>
param(
  [int]$Hwnd,
  [int]$X,
  [int]$Y,
  [string]$OutDir = 'out',
  [string]$Tag = 'local'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class W32 {
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hwnd, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr hwnd, ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr res);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
}
"@

$hwndPtr = [IntPtr]$Hwnd
# 关键：先声明 per-monitor DPI 感知，否则 GetWindowRect / 截图 / 点击坐标全被系统虚拟化成逻辑像素
# （实测：不声明时 1920x1200 的窗口会被报成 1280x800，点击必偏）
$dpiAware = $false
try { $dpiAware = [W32]::SetProcessDpiAwarenessContext([IntPtr](-4)) } catch { $dpiAware = $false }
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$timings = [ordered]@{ dpiAware = $dpiAware }

# 窗口与 DPI 信息
$wr = New-Object W32+RECT; [void][W32]::GetWindowRect($hwndPtr, [ref]$wr)
$cr = New-Object W32+RECT; [void][W32]::GetClientRect($hwndPtr, [ref]$cr)
$cp = New-Object W32+POINT; $cp.X = 0; $cp.Y = 0; [void][W32]::ClientToScreen($hwndPtr, [ref]$cp)
$dpi = [W32]::GetDpiForWindow($hwndPtr)

function Capture([string]$path) {
  $w = $wr.Right - $wr.Left
  $h = $wr.Bottom - $wr.Top
  $bmp = New-Object System.Drawing.Bitmap($w, $h)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $hdc = $g.GetHdc()
  $okPrint = [W32]::PrintWindow($hwndPtr, $hdc, 2)  # PW_RENDERFULLCONTENT
  $g.ReleaseHdc($hdc)
  # PrintWindow 失败时回退屏幕区域拷贝
  $method = 'printwindow'
  if (-not $okPrint) {
    $g.CopyFromScreen($wr.Left, $wr.Top, 0, 0, (New-Object System.Drawing.Size($w, $h)))
    $method = 'screen'
  }
  $g.Dispose()
  $full = Join-Path (Resolve-Path $OutDir) $path
  $bmp.Save($full, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  return $method
}

# 1) 截图（含窗口边框，物理像素）
$s0 = $sw.Elapsed.TotalMilliseconds
$m1 = Capture "$Tag-before.png"
$timings.captureBeforeMs = [math]::Round($sw.Elapsed.TotalMilliseconds - $s0, 1)
$timings.captureBeforeMethod = $m1

# 2) 置前
$s1 = $sw.Elapsed.TotalMilliseconds
[void][W32]::SetForegroundWindow($hwndPtr)
Start-Sleep -Milliseconds 350
$timings.activateMs = [math]::Round($sw.Elapsed.TotalMilliseconds - $s1, 1)
$timings.foregroundIsTarget = ([W32]::GetForegroundWindow() -eq $hwndPtr)

# 3) 物理坐标点击（SendInput 等价：SetCursorPos + mouse_event）
$s2 = $sw.Elapsed.TotalMilliseconds
[void][W32]::SetCursorPos($X, $Y)
[W32]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)  # LEFTDOWN
[W32]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)  # LEFTUP
$timings.clickMs = [math]::Round($sw.Elapsed.TotalMilliseconds - $s2, 1)

# 4) 等界面响应后再截图
Start-Sleep -Milliseconds 600
$s3 = $sw.Elapsed.TotalMilliseconds
$m2 = Capture "$Tag-after.png"
$timings.captureAfterMs = [math]::Round($sw.Elapsed.TotalMilliseconds - $s3, 1)
$timings.captureAfterMethod = $m2

$timings.totalMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)

[ordered]@{
  ok = $true
  channel = 'local-os-input'
  hwnd = $Hwnd
  windowRect = @{ x = $wr.Left; y = $wr.Top; w = $wr.Right - $wr.Left; h = $wr.Bottom - $wr.Top }
  clientRect = @{ w = $cr.Right - $cr.Left; h = $cr.Bottom - $cr.Top }
  clientOriginScreen = @{ x = $cp.X; y = $cp.Y }
  dpi = $dpi
  dpr = [math]::Round($dpi / 96.0, 2)
  clickPoint = @{ x = $X; y = $Y }
  timingsMs = $timings
} | ConvertTo-Json -Depth 5
