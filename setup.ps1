param(
  [switch]$Headless,
  [string]$Root = 'C:\pickle-bridge',
  [string]$Passcode = ''
)

# ============================================================================
#  BuilderStudioLab · Pickle PC Bridge - 원클릭 GUI 설치 마법사 (Windows 10 / 11)
#  빌더스튜디오랩 · 내 PC 원격 AI 브릿지 3분 세팅 키트
#
#  실행 방법 (한 줄)
#    irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1 | iex
#  콘솔(헤드리스) 실행 (GUI 없이) — 비밀번호를 함께 넘기거나 콘솔에서 입력받습니다
#    powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1))) -Headless"
#    powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1))) -Headless -Passcode '비밀번호'"
#
#  ※ 설치 시작 전에 비밀번호 게이트를 통과해야 합니다.
#    - 비밀번호 평문은 이 스크립트·저장소에 저장되지 않습니다.
#    - 실행할 때마다 GitHub 의 passcode.sha256 파일을 실시간(?t=타임스탬프)으로 내려받아,
#      입력한 비밀번호의 SHA-256 해시와 비교합니다. passcode.sha256 값만 바꾸면 즉시 적용됩니다.
#  ※ setup.ps1 을 파일로 받아 실행할 때(Windows PowerShell 5.1)는 UTF-8 로 읽어서 실행:
#    powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText('.\setup.ps1', [Text.Encoding]::UTF8)))"
#
#  이 스크립트 하나로 아래가 모두 자동으로 설정됩니다.
#   1) 설치 폴더·보안 토큰 생성 (C:\pickle-bridge, 32자리 랜덤 hex 토큰)
#   2) 브릿지 v2.1 보안 강화 엔진 · 2분 자동복구 워치독 · 키 교체 도구(rotate-keys.ps1) 배치
#   3) Windows 자동 시작 스케줄러 등록 & 실행
#   4) Tailscale 로그인 & 원격 터널(Funnel) 연결 (버튼으로 로그인 안내/재확인 지원)
#   5) 연결 테스트(/ping) 및 완료 - AI에게 보낼 연결 정보 생성
#
#  ※ 이 스크립트는 특정 PC의 실제 토큰이나 주소를 담고 있지 않은 범용 템플릿입니다.
#    실행할 때마다 새 토큰을 만들고, 현재 PC의 Tailscale 주소를 읽어 설정합니다.
#    여러 번 다시 실행해도 안전합니다.
#  ※ irm <url> | iex 로 실행해 파일 경로 정보가 비어 있어도 안전하게 동작합니다.
#    (스크립트는 파일 경로에 의존하지 않고 설치 폴더를 직접 사용합니다)
# ============================================================================

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Root)) { $Root = 'C:\pickle-bridge' }
$Root = $Root.TrimEnd('\', '/')
if ($Root.Length -le 2) { $Root = 'C:\pickle-bridge' }

$Port         = 8787
$TokenFile    = Join-Path $Root 'token.txt'
$UrlFile      = Join-Path $Root 'public-url.txt'
$InfoFile     = Join-Path $Root 'AI-연결정보.txt'
$TaskBridge   = 'PicklePCBridge'
$TaskWatchdog = 'PicklePCWatchdog'
$KitRepoUrl   = 'https://github.com/apoco211/pickle-bridge-kit'
$SetupUrl     = 'https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1'
$script:CopyButtonText = '👇 📋 접속 정보 복사 — AI에게 보낼 연결 정보 한 번에'

$script:IsWin = ($env:OS -eq 'Windows_NT') -or ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT)


# Windows PowerShell 5.1 에서 https(https://*.ts.net) 호출이 되도록 TLS 1.2 보장
try {
  if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  }
} catch { }

# PowerShell 7(.NET Core+)에서는 CryptographicOperations.FixedTimeEquals 를 쓰도록 작은 C# 헬퍼를 미리 컴파일합니다.
# Windows PowerShell 5.1(.NET Framework 4.x)에는 이 API가 없어서 Test-SecureEqual 안의 비단축 XOR 루프를 씁니다.
try {
  if (($PSVersionTable.PSVersion.Major -ge 6) -and (-not ('PickleBridgeSecure' -as [type]))) {
    Add-Type -TypeDefinition 'public static class PickleBridgeSecure { public static bool FixedEq(byte[] a, byte[] b) { if (a == null || b == null) return false; if (a.Length != b.Length) return false; return System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(a, b); } }' -ErrorAction Stop
  }
} catch { }

# ============================================================================
#  UI / 로그 공통 도우미
# ============================================================================
$script:Ui = $null
$script:UiClosed = $false
$script:CurrentStep = 1
$script:PasscodeOk = $false

function Get-UiColor {
  param([string]$Hex)
  try { return [System.Drawing.ColorTranslator]::FromHtml($Hex) } catch { return [System.Drawing.Color]::Black }
}

function Pump-Ui {
  if ($null -eq $script:Ui) { return }
  try { [System.Windows.Forms.Application]::DoEvents() } catch { }
}

function Assert-UiAlive {
  if ($script:UiClosed) {
    throw (New-Object System.OperationCanceledException('설치 창이 닫혀 중단되었습니다.'))
  }
}

function Wait-Ui {
  param([int]$Milliseconds)
  if ($null -eq $script:Ui) {
    Start-Sleep -Milliseconds $Milliseconds
    return
  }
  $end = (Get-Date).AddMilliseconds($Milliseconds)
  while ((Get-Date) -lt $end) {
    Pump-Ui
    Assert-UiAlive
    $remain = [int](($end - (Get-Date)).TotalMilliseconds)
    if ($remain -le 0) { break }
    Start-Sleep -Milliseconds ([Math]::Min(100, $remain))
  }
  Pump-Ui
}

function Push-UiLog {
  param([string]$Level, [string]$Text)
  if ($null -eq $script:Ui) { return }
  try {
    $box = $script:Ui.LogBox
    if ($null -eq $box) { return }
    $stamp = Get-Date -Format 'HH:mm:ss'
    $tag = ''
    switch ($Level) {
      'ok'   { $tag = '[OK] ' }
      'warn' { $tag = '[주의] ' }
      'err'  { $tag = '[오류] ' }
      'step' { $tag = '── ' }
      default { $tag = '' }
    }
    $line = $stamp + '  ' + $tag + $Text
    if ($box.TextLength -gt 0) { $box.AppendText("`r`n") }
    $box.AppendText($line)
    $box.SelectionStart = $box.TextLength
    $box.ScrollToCaret()
  } catch { }
}

function Write-Step([string]$text) {
  Write-Host ''
  Write-Host ('=== ' + $text + ' ===') -ForegroundColor Cyan
  Push-UiLog 'step' $text
}

function Write-Ok([string]$text) {
  Write-Host ('  [OK]   ' + $text) -ForegroundColor Green
  Push-UiLog 'ok' $text
}

function Write-Info([string]$text) {
  Write-Host ('         ' + $text)
  Push-UiLog 'info' $text
}

function Write-WarnMsg([string]$text) {
  Write-Host ('  [주의] ' + $text) -ForegroundColor Yellow
  Push-UiLog 'warn' $text
}

function Write-ErrMsg([string]$text) {
  Write-Host ('  [오류] ' + $text) -ForegroundColor Red
  Push-UiLog 'err' $text
}

function Set-StatusUi {
  param([string]$Text, [string]$ColorHex = '#334155')
  if ($null -eq $script:Ui) { return }
  try {
    $script:Ui.StatusLabel.Text = $Text
    $script:Ui.StatusLabel.ForeColor = Get-UiColor $ColorHex
    Pump-Ui
  } catch { }
}

function Set-ProgressUi {
  param([int]$Percent)
  if ($Percent -lt 0) { $Percent = 0 }
  if ($Percent -gt 100) { $Percent = 100 }
  if ($null -eq $script:Ui) { return }
  try {
    $w = [int][Math]::Round($script:Ui.BarWidth * $Percent / 100.0)
    $script:Ui.BarFill.Width = $w
    $script:Ui.PercentLabel.Text = ('' + $Percent + '%')
    if ($Percent -ge 100) { $script:Ui.BarFill.BackColor = Get-UiColor '#16A34A' }
    else { $script:Ui.BarFill.BackColor = Get-UiColor '#2563EB' }
    Pump-Ui
  } catch { }
}

function Set-StepState {
  param([int]$Step, [string]$State, [string]$Detail = '')
  $script:CurrentStep = $Step
  if ($null -eq $script:Ui) { return }
  try {
    $i = $Step - 1
    $icon  = $script:Ui.StepIcons[$i]
    $title = $script:Ui.StepTitles[$i]
    $det   = $script:Ui.StepDetails[$i]
    $chip  = $script:Ui.StepChips[$i]
    switch ($State) {
      'active' {
        $icon.Text = '●'; $icon.ForeColor = Get-UiColor '#2563EB'
        $chip.Text = '진행 중'; $chip.ForeColor = Get-UiColor '#2563EB'
        $title.ForeColor = Get-UiColor '#0F172A'
      }
      'done' {
        $icon.Text = '✓'; $icon.ForeColor = Get-UiColor '#16A34A'
        $chip.Text = '완료'; $chip.ForeColor = Get-UiColor '#16A34A'
        $title.ForeColor = Get-UiColor '#334155'
      }
      'warn' {
        $icon.Text = '!'; $icon.ForeColor = Get-UiColor '#D97706'
        $chip.Text = '확인 필요'; $chip.ForeColor = Get-UiColor '#D97706'
        $title.ForeColor = Get-UiColor '#334155'
      }
      'error' {
        $icon.Text = '✕'; $icon.ForeColor = Get-UiColor '#DC2626'
        $chip.Text = '실패'; $chip.ForeColor = Get-UiColor '#DC2626'
        $title.ForeColor = Get-UiColor '#334155'
      }
      default {
        $icon.Text = '○'; $icon.ForeColor = Get-UiColor '#94A3B8'
        $chip.Text = '대기'; $chip.ForeColor = Get-UiColor '#94A3B8'
        $title.ForeColor = Get-UiColor '#475569'
      }
    }
    if ($Detail) { $det.Text = $Detail }
    Pump-Ui
  } catch { }
}

# ============================================================================
#  설치 비밀번호 게이트 (실시간 SHA-256 해시 대조)
# ============================================================================
#  · 비밀번호 평문은 스크립트·저장소 어디에도 저장하지 않습니다.
#  · GitHub 의 passcode.sha256 파일을 매번 새로 내려받아(?t=타임스탬프, 캐시 우회)
#    입력한 비밀번호의 SHA-256 해시와 비교하므로, 그 파일의 값만 바꾸면
#    setup.ps1 을 수정하지 않고도 즉시 새 비밀번호가 적용됩니다.
$PasscodeHashUrl = 'https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/passcode.sha256'

function Get-Sha256Hex {
  param([string]$Text)
  if ($null -eq $Text) { $Text = '' }
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $hash = $sha.ComputeHash($bytes)
    return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
  } finally {
    try { $sha.Dispose() } catch { }
  }
}

function Get-PasscodeHash {
  # GitHub 원본 passcode.sha256 을 캐시 없이 실시간으로 내려받아 64자리 hex 해시를 돌려줍니다.
  $url = $PasscodeHashUrl + '?t=' + [string]([DateTime]::UtcNow.Ticks)
  $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 15 -Headers @{ 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' }
  $content = ''
  if ($null -ne $resp) {
    try {
      if ($resp.Content -is [byte[]]) { $content = [System.Text.Encoding]::UTF8.GetString($resp.Content) }
      else { $content = [string]$resp.Content }
    } catch { $content = '' }
  }
  $m = [regex]::Match($content, '(?i)([0-9a-f]{64})')
  if (-not $m.Success) { return '' }
  return $m.Groups[1].Value.ToLowerInvariant()
}

function Get-Sha256Bytes {
  param([string]$Text)
  if ($null -eq $Text) { $Text = '' }
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    return [byte[]]$sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
  } finally {
    try { $sha.Dispose() } catch { }
  }
}

function Test-SecureEqual {
  # 상수시간 비밀값 비교: 양쪽을 SHA-256(고정 32바이트)으로 해시한 뒤 단축평가 없이 비교합니다.
  # PowerShell 7 에서는 CryptographicOperations.FixedTimeEquals, PowerShell 5.1 에서는 비단축 XOR 루프.
  param([string]$A, [string]$B)
  $da = Get-Sha256Bytes ([string]$A)
  $db = Get-Sha256Bytes ([string]$B)
  try {
    $t = 'PickleBridgeSecure' -as [type]
    if (($null -ne $t) -and ($da.Length -eq $db.Length)) { return [bool]$t::FixedEq($da, $db) }
  } catch { }
  $diff = 0
  for ($i = 0; $i -lt $da.Length; $i++) {
    $yb = 0
    if ($i -lt $db.Length) { $yb = $db[$i] }
    $diff = $diff -bor ($da[$i] -bxor $yb)
  }
  if ($da.Length -ne $db.Length) { return $false }
  return ($diff -eq 0)
}

function Test-Passcode {
  param([string]$Code, [string]$ExpectedHash)
  if ($null -eq $Code) { return $false }
  $clean = $Code.Trim()
  if ($clean.Length -eq 0) { return $false }
  if ([string]::IsNullOrEmpty($ExpectedHash)) { return $false }
  return (Test-SecureEqual (Get-Sha256Hex $clean) $ExpectedHash.ToLowerInvariant())
}

function Read-PasscodeFromConsole {
  # 리다이렉트된 입력(파이프)이 있으면 그 줄을 읽고, 아니면 콘솔 입력(Read-Host)을 받습니다.
  try {
    if ([Console]::IsInputRedirected) {
      $line = [Console]::ReadLine()
      if ($null -ne $line) { return [string]$line }
    }
  } catch { }
  try { return [string](Read-Host '설치 비밀번호(코드)를 입력해 주세요') } catch { return '' }
}

# ============================================================================
#  기본 도우미 (기존 kit 기능 그대로)
# ============================================================================
function Test-IsAdmin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Backup-Existing {
  param([string]$Dir)
  $names = @('pc-bridge.ps1', 'watch-bridge.ps1', 'restart-bridge.ps1', 'diagnose-bridge.ps1', 'rotate-keys.ps1', '브릿지-점검-복구.bat', 'token.txt', 'render-key.txt', 'license.json', 'license-cache.json', 'device-id.txt', 'public-url.txt', 'AI-연결정보.txt')
  $existing = @()
  foreach ($n in $names) {
    if (Test-Path (Join-Path $Dir $n)) { $existing += $n }
  }
  if ($existing.Count -eq 0) { return $null }
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $bdir = Join-Path $Dir ('backup-' + $stamp)
  New-Item -ItemType Directory -Path $bdir -Force | Out-Null
  foreach ($n in $existing) {
    Copy-Item -Path (Join-Path $Dir $n) -Destination (Join-Path $bdir $n) -Force
  }
  return $bdir
}

function New-BridgeToken {
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $bytes = New-Object byte[] 16
  try {
    $rng.GetBytes($bytes)
  } finally {
    try { $rng.Dispose() } catch { }
  }
  $hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
  return $hex
}

function New-DesktopShortcut {
  param([string]$BatPath, [string]$Dir)
  if (-not $script:IsWin) { return '' }
  try {
    $desktop = [Environment]::GetFolderPath('Desktop')
    if (-not $desktop) { $desktop = Join-Path $env:USERPROFILE 'Desktop' }
    if (-not (Test-Path $desktop)) { return '' }
    $lnk = Join-Path $desktop ('내 PC 브릿지 점검·복구.lnk')
    $sh = New-Object -ComObject WScript.Shell
    $sc = $sh.CreateShortcut($lnk)
    $sc.TargetPath = $BatPath
    $sc.WorkingDirectory = $Dir
    $sc.WindowStyle = 7
    $sc.Description = 'Pickle PC Bridge 자가진단 · 원클릭 복구'
    try { $sc.IconLocation = 'powershell.exe,0' } catch { }
    $sc.Save()
    if (Test-Path $lnk) { return $lnk }
  } catch { }
  return ''
}

function Find-Tailscale {
  $cands = @()
  if ($env:ProgramFiles) { $cands += (Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe') }
  $pf86 = ${env:ProgramFiles(x86)}
  if ($pf86) { $cands += (Join-Path $pf86 'Tailscale\tailscale.exe') }
  foreach ($c in $cands) {
    if ($c -and (Test-Path $c)) { return $c }
  }
  try {
    $cmd = Get-Command 'tailscale.exe' -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return $cmd.Source }
  } catch { }
  return $null
}

function Convert-ProcessOutputToText {
  # 외부 프로그램 출력 바이트를 한글 깨짐 없이 문자열로 바꿉니다.
  #  winget 은 UTF-8 로 출력하는 경우가 많고, 한국어 Windows 기본 코드페이지(CP949)로
  #  나오는 경우도 있어서 UTF-8(엄격 모드)을 먼저 시도하고 실패하면 CP949 로 읽습니다.
  param([byte[]]$Bytes)
  if ($null -eq $Bytes -or $Bytes.Length -eq 0) { return '' }
  try {
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    return $strictUtf8.GetString($Bytes)
  } catch { }
  try {
    return [System.Text.Encoding]::GetEncoding(949).GetString($Bytes)
  } catch { }
  return [System.Text.Encoding]::UTF8.GetString($Bytes)
}

function Invoke-CaptureProcessText {
  # 외부 콘솔 프로그램(winget 등)을 실행하고 표준출력+표준오류를 한글 깨짐 없이 돌려줍니다.
  #  - 대기 중에도 Wait-Ui 로 GUI 메시지 루프를 돌려 설치 창이 멈추지 않게 합니다.
  #  - [Console]::OutputEncoding 은 콘솔이 없는 exe(ps2exe -noConsole)에서 오류가 날 수 있어 try/catch 로 감쌉니다.
  param([string]$FilePath, [string[]]$Arguments = @(), [int]$TimeoutSec = 900)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $FilePath
  $argLine = @()
  foreach ($a in $Arguments) {
    $s = [string]$a
    if ($s -match '[\s"]') { $argLine += ('"' + ($s -replace '"', '\"') + '"') } else { $argLine += $s }
  }
  $psi.Arguments = ($argLine -join ' ')
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true

  $prevOutEnc = $null
  try { $prevOutEnc = [Console]::OutputEncoding; [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

  $p = $null
  $outMs = New-Object System.IO.MemoryStream
  $errMs = New-Object System.IO.MemoryStream
  try {
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    [void]$p.Start()
    $outTask = $p.StandardOutput.BaseStream.CopyToAsync($outMs)
    $errTask = $p.StandardError.BaseStream.CopyToAsync($errMs)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $timedOut = $false
    while (-not $p.HasExited) {
      if ((Get-Date) -gt $deadline) { $timedOut = $true; break }
      Wait-Ui 200
    }
    if ($timedOut) { try { $p.Kill() } catch { } }
    try { [void]$p.WaitForExit(5000) } catch { }
    try { [void]$outTask.Wait(3000) } catch { }
    try { [void]$errTask.Wait(3000) } catch { }
    $exitCode = -1
    if (-not $timedOut) { try { $exitCode = $p.ExitCode } catch { } }
    $outText = Convert-ProcessOutputToText ($outMs.ToArray())
    $errText = Convert-ProcessOutputToText ($errMs.ToArray())
    $all = ($outText + "`n" + $errText).Trim()
    return [pscustomobject]@{ ExitCode = $exitCode; Output = $all; TimedOut = $timedOut }
  } finally {
    if ($p) {
      try { if (-not $p.HasExited) { $p.Kill() } } catch { }
      try { $p.Dispose() } catch { }
    }
    try { $outMs.Dispose() } catch { }
    try { $errMs.Dispose() } catch { }
    if ($null -ne $prevOutEnc) { try { [Console]::OutputEncoding = $prevOutEnc } catch { } }
  }
}

function Wait-TailscaleInstalled {
  param([int]$Attempts = 24, [int]$IntervalMs = 5000)
  for ($i = 0; $i -lt $Attempts; $i++) {
    $found = Find-Tailscale
    if ($found) { return $found }
    Wait-Ui $IntervalMs
  }
  return $null
}

function Install-TailscaleFromExe {
  # winget 설치 실패(오류 1603 등) 또는 설치 후 tailscale.exe 미발견 시 자동 폴백.
  # 공식 최신 주소는 302 리다이렉트됩니다. (2026-12-23 확인: /stable/tailscale-setup-latest.exe
  #   -> 302 /stable/tailscale-setup-1.106.6.exe, HTTP 200, 약 1.1MB, Tailscale Inc. 코드서명, WiX Burn 설치기)
  $url = 'https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe'
  if ([string]::IsNullOrWhiteSpace($env:TEMP)) {
    Write-WarnMsg '임시 폴더(TEMP)를 찾지 못해 자동 설치 파일을 내려받을 수 없습니다.'
    return $null
  }
  $exe = Join-Path $env:TEMP 'tailscale-setup.exe'
  $prevProgress = $null
  try { $prevProgress = $ProgressPreference; $ProgressPreference = 'SilentlyContinue' } catch { }
  try {
    try { if (Test-Path $exe) { Remove-Item -Path $exe -Force -ErrorAction SilentlyContinue } } catch { }
    Write-Info ('Tailscale 공식 설치 파일을 내려받습니다: ' + $url)
    try {
      Invoke-WebRequest -Uri $url -OutFile $exe -UseBasicParsing -ErrorAction Stop
    } catch {
      Write-WarnMsg ('설치 파일 다운로드 실패: ' + $_.Exception.Message)
      return $null
    }
    if (-not (Test-Path $exe)) {
      Write-WarnMsg '설치 파일이 내려받아지지 않았습니다.'
      return $null
    }
    $size = 0
    try { $size = (Get-Item -Path $exe).Length } catch { }
    if ($size -lt 200000) {
      Write-WarnMsg ('내려받은 설치 파일이 너무 작습니다 (' + $size + ' bytes). 자동 설치를 중단합니다.')
      return $null
    }
    Write-Ok ('설치 파일 다운로드 완료 (' + [Math]::Round($size / 1MB, 1) + ' MB)')

    # 내려받은 파일의 코드 서명 확인 (위·변조/다른 서명자면 자동 실행하지 않음)
    try {
      $sig = Get-AuthenticodeSignature -FilePath $exe -ErrorAction Stop
      $sigStatus = [string]$sig.Status
      $signer = ''
      try { if ($sig.SignerCertificate) { $signer = [string]$sig.SignerCertificate.Subject } } catch { }
      if ($sigStatus -eq 'Valid') {
        if ($signer -and ($signer -notmatch 'Tailscale')) {
          Write-WarnMsg ('설치 파일 서명자가 Tailscale이 아닙니다: ' + $signer)
          return $null
        }
        Write-Ok '설치 파일 서명 확인 완료 (Tailscale Inc.)'
      } elseif ($sigStatus -eq 'HashMismatch' -or $sigStatus -eq 'NotSigned') {
        Write-WarnMsg ('설치 파일 서명이 올바르지 않습니다 (' + $sigStatus + '). 자동 설치를 중단합니다.')
        return $null
      } else {
        Write-Info ('설치 파일 서명 상태: ' + $sigStatus + ' — 설치는 계속 진행합니다.')
      }
    } catch {
      Write-Info ('설치 파일 서명 확인을 건너뜁니다: ' + $_.Exception.Message)
    }

    Write-Info 'Tailscale 자동 설치를 시작합니다 (/install /quiet /norestart) — 내려받기·설치에 몇 분 걸릴 수 있습니다...'
    $code = $null
    $proc = $null
    try {
      $proc = Start-Process -FilePath $exe -ArgumentList @('/install', '/quiet', '/norestart') -PassThru -ErrorAction Stop
    } catch {
      Write-WarnMsg ('자동 설치 실행 오류: ' + $_.Exception.Message)
    }
    $quietStillRunning = $false
    if ($proc) {
      $deadline = (Get-Date).AddSeconds(900)
      while ((Get-Date) -lt $deadline) {
        $alive = $true
        try { $alive = -not $proc.HasExited } catch { $alive = $false }
        if (-not $alive) { break }
        Wait-Ui 300
      }
      try { if (-not $proc.HasExited) { $quietStillRunning = $true } } catch { }
      try { if ($proc.HasExited) { $code = $proc.ExitCode } } catch { }
      try { $proc.Dispose() } catch { }
      if ($null -ne $code) { Write-Info ('설치 프로그램 종료 코드: ' + $code) }
    }

    $found = Wait-TailscaleInstalled -Attempts 12 -IntervalMs 5000
    if ($found) {
      Write-Ok ('Tailscale 설치 완료: ' + $found)
      return $found
    }
    if ($quietStillRunning) {
      Write-WarnMsg '자동 설치가 아직 진행 중입니다. 잠시 기다린 뒤 [재확인]을 누르거나 이 스크립트를 다시 실행해 주세요.'
      return $null
    }

    # 무인(/quiet) 설치가 끝나지 않았으면 일반 설치 창을 띄워 사용자가 [Install]을 누르게 합니다.
    Write-WarnMsg '무인 설치가 완료되지 않아 일반 설치 창을 엽니다. 창에서 [Install] 버튼을 눌러 주세요...'
    $proc2 = $null
    try {
      $proc2 = Start-Process -FilePath $exe -PassThru -ErrorAction Stop
    } catch {
      Write-WarnMsg ('설치 창 실행 오류: ' + $_.Exception.Message)
    }
    if ($proc2) {
      $deadline2 = (Get-Date).AddSeconds(240)
      while ((Get-Date) -lt $deadline2) {
        $alive2 = $true
        try { $alive2 = -not $proc2.HasExited } catch { $alive2 = $false }
        if (-not $alive2) { break }
        $found = Find-Tailscale
        if ($found) { break }
        Wait-Ui 500
      }
      try { $proc2.Dispose() } catch { }
    }
    $found = Wait-TailscaleInstalled -Attempts 12 -IntervalMs 5000
    if ($found) {
      Write-Ok ('Tailscale 설치 완료: ' + $found)
      return $found
    }
    return $null
  } finally {
    if ($null -ne $prevProgress) { try { $ProgressPreference = $prevProgress } catch { } }
    try { if (Test-Path $exe) { Remove-Item -Path $exe -Force -ErrorAction SilentlyContinue } } catch { }
  }
}

function Ensure-TailscaleRequiredServices {
  # Tailscale 설치 전에 Windows 필수 서비스 4종의 상태를 점검하고 꺼져 있으면 복구합니다.
  #  - Dnscache(DNS Client), iphlpsvc(IP Helper), netprofm(Network List Service), WinHttpAutoProxySvc
  #  - 실측 사례: Windows 10 21H2 에서 Dnscache 가 Stopped/Disabled → winget·공식 .exe 모두 1603(0x80070643) 실패
  #  - 전부 Running 이면 로그 없이 'Ok' 로 통과합니다. (일반 PC 무간섭 · 재부팅 안내 없음)
  #  - Disabled 는 '사용함(자동)'으로 바꾸되, 재부팅해야 켜지는 서비스(Dnscache 등)가 있으면
  #    설치를 밀어붙이지 않고(1603 방지) 재부팅 후 재실행을 안내한 뒤 안전 중단합니다. 재부팅을 자동 실행하지 않습니다.
  #  - 반환값: 'Ok' | 'RebootRequired' | 'ManualRequired'
  $names = @('Dnscache', 'iphlpsvc', 'netprofm', 'WinHttpAutoProxySvc')
  $changed = @()
  $manual  = @()
  $rebootNeed = $false

  foreach ($name in $names) {
    $svc = $null
    try { $svc = Get-Service -Name $name -ErrorAction SilentlyContinue } catch { }
    if ($null -eq $svc) { continue }
    try {
      if ([string]$svc.Status -eq 'Running') { continue }

      # '사용 안 함(Disabled)' 판정은 레지스트리 Start=4 로 합니다.
      # (Windows PowerShell 5.1 의 Get-Service 에는 StartType 속성이 없습니다)
      $startVal = $null
      try {
        $svcKey = Get-ItemProperty -Path ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $name) -Name 'Start' -ErrorAction Stop
        if ($null -ne $svcKey -and $null -ne $svcKey.Start) { $startVal = [int]$svcKey.Start }
      } catch { }
      if ($null -eq $startVal) {
        try {
          $qcOut = (& sc.exe qc $name 2>$null | Out-String)
          if ($qcOut -match 'START_TYPE\s*:\s*4|DISABLED') { $startVal = 4 }
        } catch { }
      }
      $isDisabled = ($startVal -eq 4)

      if (-not $isDisabled) {
        # 멈춰 있지만 '사용 안 함'은 아님 → 시작 시도 후 정상 진행
        try {
          Start-Service -Name $name -ErrorAction Stop
          try { $svc.Refresh() } catch { }
          if ([string]$svc.Status -eq 'Running') {
            Write-Ok ('멈춰 있던 필수 Windows 서비스를 다시 시작했습니다: ' + $name)
            continue
          }
        } catch { }
        Write-WarnMsg ('필수 Windows 서비스(' + $name + ')가 멈춰 있지만 자동으로 시작하지 못했습니다. (현재: ' + [string]$svc.Status + ')')
        $manual += ('Start-Service ' + $name)
        continue
      }

      # '사용 안 함(Disabled)' 상태
      $changed += $name
      if ($name -eq 'Dnscache') {
        # Disabled 면 Set-Service 가 막히는 경우가 있어 레지스트리 Start=2(자동)로 직접 변경합니다.
        # 이 변경은 재부팅 1회 후에 적용됩니다.
        $regArgs = @('add', 'HKLM\SYSTEM\CurrentControlSet\Services\Dnscache', '/v', 'Start', '/t', 'REG_DWORD', '/d', '2', '/f')
        $regOk = $false
        try {
          $r = Invoke-CaptureProcessText -FilePath 'reg.exe' -Arguments $regArgs -TimeoutSec 60
          $regOut = [string]$r.Output
          if ($regOut -and $regOut.Trim()) {
            ($regOut -split "`n" | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }) | Select-Object -Last 3 | ForEach-Object { Write-Info ('reg.exe: ' + $_) }
          }
          if ($r.ExitCode -eq 0) { $regOk = $true }
        } catch { }
        if ($regOk) {
          $rebootNeed = $true
          Write-WarnMsg 'Windows 필수 서비스 Dnscache 가 ''사용 안 함(Disabled)'' 상태여서 레지스트리 Start=2(사용함/자동)로 바꿨습니다. → 재부팅 후 적용됩니다.'
        } else {
          $rebootNeed = $true
          Write-WarnMsg 'Windows 필수 서비스 Dnscache 를 ''사용함(자동)''으로 바꾸지 못했습니다.'
          $manual += 'reg add "HKLM\SYSTEM\CurrentControlSet\Services\Dnscache" /v Start /t REG_DWORD /d 2 /f'
        }
      } else {
        # 그 외 서비스: Set-Service -StartupType Automatic + Start-Service 시도 (실패 시 레지스트리 Start=2 보조)
        $changedOk = $false
        try {
          Set-Service -Name $name -StartupType Automatic -ErrorAction Stop
          $changedOk = $true
        } catch { }
        if (-not $changedOk) {
          try {
            $r2 = Invoke-CaptureProcessText -FilePath 'reg.exe' -Arguments @('add', ('HKLM\SYSTEM\CurrentControlSet\Services\' + $name), '/v', 'Start', '/t', 'REG_DWORD', '/d', '2', '/f') -TimeoutSec 60
            if ($r2.ExitCode -eq 0) { $changedOk = $true }
          } catch { }
        }
        if (-not $changedOk) {
          Write-WarnMsg ('Windows 필수 서비스(' + $name + ')를 ''사용함(자동)''으로 바꾸지 못했습니다.')
          $manual += ('sc config ' + $name + ' start= auto')
          continue
        }
        $started = $false
        try {
          Start-Service -Name $name -ErrorAction Stop
          try { $svc.Refresh() } catch { }
          if ([string]$svc.Status -eq 'Running') { $started = $true }
        } catch { }
        if ($started) {
          Write-Ok ('Windows 필수 서비스(' + $name + ')를 ''사용함(자동)''으로 바꾸고 시작했습니다.')
        } else {
          $rebootNeed = $true
          Write-WarnMsg ('Windows 필수 서비스(' + $name + ')를 ''사용함(자동)''으로 바꿨습니다. (아직 시작 전 → 재부팅 후 적용)')
        }
      }
    } catch { }
  }

  if ($manual.Count -gt 0) {
    Write-WarnMsg 'Windows 필수 서비스를 자동으로 바꾸지 못한 항목이 있습니다. 관리자 권한 명령 프롬프트에서 아래 명령을 한 번 실행해 주세요:'
    foreach ($m in $manual) { Write-Info ('수동 조치 명령: ' + $m) }
    Write-Info '명령 실행 후 PC를 1회 재부팅한 뒤 이 설치 파일을 다시 실행해 주세요.'
    return 'ManualRequired'
  }

  if ($rebootNeed) {
    $label = 'Dnscache 등'
    if ($changed.Count -gt 0) { $label = ($changed -join ', ') + ' 등' }
    $line1 = '[조치] Windows 필수 서비스(' + $label + ')가 꺼져 있어 자동으로 ''사용함(자동)''으로 바꿨습니다.'
    $line2 = 'PC를 1회 재부팅한 뒤 이 설치 파일을 다시 실행해 주세요.'
    Write-Host ''
    Write-Host ('  ' + $line1) -ForegroundColor Yellow
    Write-Host ('  ' + $line2) -ForegroundColor Yellow
    Write-Host ''
    Push-UiLog 'warn' $line1
    Push-UiLog 'warn' $line2
    # GUI 로 실행 중이면 같은 내용을 안내 창으로 한 번 더 보여 줍니다. (확인 버튼만 · 재부팅 강제 실행 없음)
    if ($null -ne $script:Ui) {
      try {
        $owner = $null
        try { $owner = $script:Ui.Form } catch { }
        $mbText = $line1 + "`r`n" + $line2
        if ($null -ne $owner) {
          [void][System.Windows.Forms.MessageBox]::Show($owner, $mbText, 'Pickle PC Bridge 설치', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
        } else {
          [void][System.Windows.Forms.MessageBox]::Show($mbText, 'Pickle PC Bridge 설치', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
        }
      } catch { }
    }
    return 'RebootRequired'
  }

  return 'Ok'
}

function Install-Tailscale {
  Write-Info 'Tailscale가 설치되어 있지 않아 자동 설치를 시도합니다...'

  # 0) 설치 전 필수 Windows 서비스 점검 (전부 정상이면 아무 로그 없이 통과)
  $svcState = Ensure-TailscaleRequiredServices
  if ($svcState -eq 'RebootRequired' -or $svcState -eq 'ManualRequired') { return $null }

  # 1) winget 시도 (출력은 UTF-8 로 디코딩해 한글 로그 깨짐 방지)
  $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
  if ($winget) {
    $wingetExe = 'winget.exe'
    try { if ($winget.Source) { $wingetExe = [string]$winget.Source } } catch { }
    Write-Info '1) winget으로 설치를 시도합니다...'
    $wingetExit = $null
    try {
      $r = Invoke-CaptureProcessText -FilePath $wingetExe -Arguments @('install', '-e', '--id', 'Tailscale.Tailscale', '--accept-package-agreements', '--accept-source-agreements') -TimeoutSec 900
      $wingetExit = $r.ExitCode
      if ($r.TimedOut) { Write-WarnMsg 'winget 응답이 없어 시간 초과로 중단했습니다.' }
      $lines = @($r.Output -split "`n" | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
      if ($lines.Count -gt 0) {
        Write-Info 'winget 출력 (마지막 부분):'
        $lines | Select-Object -Last 6 | ForEach-Object { Write-Info $_ }
      }
    } catch [System.OperationCanceledException] {
      throw
    } catch {
      Write-WarnMsg ('winget 실행 오류: ' + $_.Exception.Message)
    }
    if ($null -ne $wingetExit -and $wingetExit -eq 0) {
      $found = Wait-TailscaleInstalled -Attempts 12 -IntervalMs 5000
      if ($found) {
        Write-Ok ('winget으로 Tailscale 설치 완료: ' + $found)
        return $found
      }
      Write-WarnMsg 'winget 설치는 끝났지만 tailscale.exe를 찾지 못했습니다.'
    } elseif ($null -ne $wingetExit) {
      Write-WarnMsg ('winget 설치 실패 (종료 코드 ' + $wingetExit + ').')
    }
  } else {
    Write-WarnMsg 'winget 명령을 찾을 수 없습니다.'
  }

  # winget 실패 시: 필수 서비스가 원인일 수 있으므로 한 번 더 점검합니다.
  $svcState = Ensure-TailscaleRequiredServices
  if ($svcState -eq 'RebootRequired' -or $svcState -eq 'ManualRequired') { return $null }

  # 2) 자동 폴백: 공식 설치 파일(.exe) 다운로드 후 설치
  Write-WarnMsg '공식 설치 파일(.exe) 자동 폴백으로 전환합니다...'
  $tsPath = Install-TailscaleFromExe
  if ($tsPath) { return $tsPath }

  # .exe 폴백도 실패 시: 필수 서비스를 마지막으로 한 번 더 점검합니다.
  $svcState = Ensure-TailscaleRequiredServices
  if ($svcState -eq 'RebootRequired' -or $svcState -eq 'ManualRequired') { return $null }

  Write-WarnMsg 'Tailscale 자동 설치를 완료하지 못했습니다. 아래 [Tailscale 다운로드 페이지 열기] 버튼으로 직접 설치한 뒤 이 스크립트를 다시 실행해 주세요.'
  return $null
}

function Get-TailscaleStatusText {
  # tailscale status --json 원문을 돌려줍니다.
  #  - ps2exe(콘솔 없는 GUI exe)에서도 stdout 바이트를 UTF-8 로 안전하게 읽도록
  #    Invoke-CaptureProcessText 를 먼저 시도하고, 비어 있으면 기존 방식으로 폴백합니다.
  param([string]$Ts)
  $raw = ''
  try {
    $r = Invoke-CaptureProcessText -FilePath $Ts -Arguments @('status', '--json') -TimeoutSec 10
    if ($r -and -not $r.TimedOut -and $r.Output) { $raw = [string]$r.Output }
  } catch { }
  if (-not $raw -or -not $raw.Trim()) {
    try { $raw = (& $Ts status --json 2>$null | Out-String) } catch { $raw = '' }
  }
  if ($null -eq $raw) { return '' }
  return ([string]$raw)
}

function ConvertFrom-TailscaleJsonText {
  # ConvertFrom-Json 이 실패해도(앞뒤 경고/로그 잡음, 인코딩 깨짐 등)
  # 원문의 첫 '{' ~ 마지막 '}' 구간을 잘라 한 번 더 시도합니다.
  param([string]$Text)
  if (-not $Text -or -not $Text.Trim()) { return $null }
  $t = $Text.Trim()
  $tries = @($t)
  $i = $t.IndexOf('{')
  $j = $t.LastIndexOf('}')
  if ($i -ge 0 -and $j -gt $i) {
    $inner = $t.Substring($i, ($j - $i + 1))
    if ($inner -ne $t) { $tries += $inner }
  }
  foreach ($c in $tries) {
    try {
      $obj = ($c | ConvertFrom-Json)
      if ($null -ne $obj) { return $obj }
    } catch { }
  }
  return $null
}

function Get-TailscaleState {
  param([string]$Ts)
  try {
    $raw = Get-TailscaleStatusText $Ts
    if (-not $raw -or -not $raw.Trim()) { return $null }
    return (ConvertFrom-TailscaleJsonText $raw)
  } catch { return $null }
}

function Get-TailscaleStatusOneLine {
  # GUI 로그에 남길 1줄 진단용 문자열 — 토큰/키/로그인 URL 값은 가리고 앞 120자만 씁니다.
  param([string]$Raw)
  $one = ''
  if ($Raw) { $one = ([string]$Raw -replace '\s+', ' ').Trim() }
  if (-not $one) { return '(빈 응답)' }
  $one = [regex]::Replace($one, '(?i)("(?:AuthURL|Key|MachineKey|NodeKey|AuthKey|Token)"\s*:\s*")([^"]*)(")', '$1***$3')
  if ($one.Length -gt 120) { $one = $one.Substring(0, 120) }
  return $one
}

function Write-TailscaleStatusDiag {
  param([string]$Ts)
  $raw = ''
  try { $raw = Get-TailscaleStatusText $Ts } catch { $raw = '' }
  Write-Info ('[진단] tailscale status: ' + (Get-TailscaleStatusOneLine $raw))
}

function Test-TailscaleRunning {
  # ConvertFrom-Json 판정 OR 원문 정규식 판정 — 어떤 환경에서도 Running 을 놓치지 않게 합니다.
  param([string]$Ts)
  try {
    $raw = Get-TailscaleStatusText $Ts
    if (-not $raw -or -not $raw.Trim()) { return $false }
    $st = ConvertFrom-TailscaleJsonText $raw
    if ($st -and $st.BackendState -eq 'Running') { return $true }
    if ($raw -match '"BackendState"\s*:\s*"Running"') { return $true }
  } catch { }
  return $false
}

function Ensure-TailscaleService {
  try {
    $svc = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Running') {
      try { Start-Service -Name 'Tailscale' -ErrorAction Stop; Wait-Ui 4000 } catch { }
    }
  } catch { }
}

function Wait-TailscaleLogin {
  param([string]$Ts)
  Ensure-TailscaleService

  if (Test-TailscaleRunning $Ts) {
    Write-Ok 'Tailscale에 이미 로그인되어 있습니다.'
    return $true
  }

  Write-Info 'Tailscale 로그인이 필요합니다.'
  Write-Info '잠시 후 열리는 브라우저 창에서 본인 계정(Google/Microsoft/이메일)으로 로그인해 주세요.'
  Write-Info '(브라우저가 열리지 않으면, 아래에 표시되는 https://login.tailscale.com/... 주소를 직접 여세요)'
  try {
    $upOut = (& $Ts up 2>&1 | Out-String)
    ($upOut -split "`n" | Where-Object { $_.Trim() }) | ForEach-Object { Write-Info ([string]$_).Trim() }
  } catch {
    Write-WarnMsg ('tailscale up 실행 오류: ' + $_.Exception.Message)
  }

  for ($i = 0; $i -lt 60; $i++) {
    if (Test-TailscaleRunning $Ts) {
      Write-Ok 'Tailscale 로그인 완료!'
      return $true
    }
    Wait-Ui 2000
  }
  return $false
}

function Start-TailscaleUpAsync {
  param([string]$Ts)
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Ts
    $psi.Arguments = 'up'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    [System.Diagnostics.Process]::Start($psi) | Out-Null
    return $true
  } catch {
    Write-WarnMsg ('tailscale up 실행 오류: ' + $_.Exception.Message)
    return $false
  }
}

function Get-TailscaleDnsName {
  param([string]$Ts)
  try {
    $st = Get-TailscaleState $Ts
    if ($st -and $st.Self -and $st.Self.DNSName) {
      $dns = ([string]$st.Self.DNSName).Trim().TrimEnd('.')
      if ($dns) { return $dns }
    }
  } catch { }
  return $null
}

function Get-FunnelUrlFromStatus {
  param([string]$Ts)
  try {
    $out = (& $Ts funnel status 2>&1 | Out-String)
    $m = [regex]::Match($out, 'https://[A-Za-z0-9\.\-]+\.ts\.net')
    if ($m.Success) { return $m.Value }
  } catch { }
  return $null
}

function Get-PublicBase {
  param([string]$Ts)
  $dns = Get-TailscaleDnsName $Ts
  if ($dns) { return ('https://' + $dns) }
  $u = Get-FunnelUrlFromStatus $Ts
  if ($u) { return $u }
  return $null
}

function Test-FunnelConfigured {
  param([string]$Ts)
  try {
    $f = (& $Ts funnel status 2>&1 | Out-String)
    return ($f -match ('127\.0\.0\.1:' + $Port))
  } catch { return $false }
}

function Start-Funnel {
  param([string]$Ts)
  $lastOut = ''
  for ($try = 1; $try -le 2; $try++) {
    $code = -1
    try {
      $lastOut = (& $Ts funnel --bg $Port 2>&1 | Out-String)
      $code = $LASTEXITCODE
    } catch {
      $lastOut = [string]$_.Exception.Message
      $code = -1
    }
    Write-Info ('tailscale funnel --bg ' + $Port + '  ->  exit=' + $code)
    ($lastOut -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 8) | ForEach-Object { Write-Info ([string]$_).Trim() }
    if (Test-FunnelConfigured $Ts) { return $true }
    if ($code -eq 0) { return $true }
    Wait-Ui 3000
  }
  return $false
}

function Show-FunnelHelp {
  Write-WarnMsg 'Tailscale Funnel 켜는 방법 (1분):'
  Write-Info '1) 브라우저에서 https://login.tailscale.com/admin 를 열고 로그인합니다.'
  Write-Info '2) 이 PC(머신) 항목의 "..." 메뉴 > Edit... 에서 Funnel 을 켜세요.'
  Write-Info '   (또는 콘솔에 표시된 https://login.tailscale.com/f/funnel?... 링크를 열어 허용)'
  Write-Info '3) Admin 콘솔의 DNS 메뉴에서 "HTTPS Certificates" 가 꺼져 있으면 먼저 켜 주세요.'
  Write-Info ('4) 그 뒤 PowerShell 에서  tailscale funnel --bg ' + $Port + '  를 실행하거나, 이 스크립트를 다시 실행하세요.')
}

# ---------------------------------------------------------------------------
#  Windows 작업 스케줄러 등록 (관리자/비관리자 모두 대응)
#   1순위: ScheduledTasks 명령(Register-ScheduledTask)
#   2순위: schtasks.exe /Create /XML  (1순위가 권한 등으로 실패할 때)
# ---------------------------------------------------------------------------
function Register-TaskViaXml {
  param(
    [string]$Name,
    [string]$Arguments,
    [string]$Kind,
    [string]$UserSid
  )
  $argEsc = [System.Security.SecurityElement]::Escape($Arguments)
  if ($Kind -eq 'watchdog') {
    $start = (Get-Date).AddMinutes(2).ToString('yyyy-MM-ddTHH:mm:ss')
    $triggers = @"
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$UserSid</UserId>
    </LogonTrigger>
    <TimeTrigger>
      <Repetition>
        <Interval>PT2M</Interval>
        <StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
      <StartBoundary>$start</StartBoundary>
      <Enabled>true</Enabled>
    </TimeTrigger>
"@
    $execTime = 'PT10M'
    $desc = 'Pickle PC Bridge watchdog (every 2 minutes)'
  } else {
    $triggers = @"
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$UserSid</UserId>
    </LogonTrigger>
"@
    $execTime = 'PT0S'
    $desc = 'Pickle PC Bridge (auto start at logon)'
  }

  $restartBlock = ''
  if ($Kind -eq 'bridge') {
    $restartBlock = @"
    <RestartOnFailure>
      <Interval>PT1M</Interval>
      <Count>999</Count>
    </RestartOnFailure>
"@
  }

  $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>$desc</Description>
  </RegistrationInfo>
  <Triggers>
$triggers
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$UserSid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>$execTime</ExecutionTimeLimit>
    <Priority>7</Priority>
$restartBlock
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>$argEsc</Arguments>
    </Exec>
  </Actions>
</Task>
"@

  $tmpDir = $env:TEMP
  if ([string]::IsNullOrWhiteSpace($tmpDir)) { $tmpDir = [System.IO.Path]::GetTempPath() }
  $xmlPath = Join-Path $tmpDir ('pickle-task-' + $Kind + '.xml')
  $code = -1
  $out = ''
  try {
    [System.IO.File]::WriteAllText($xmlPath, $xml, [System.Text.Encoding]::Unicode)
    $out = (& schtasks.exe /Create /TN $Name /XML $xmlPath /F 2>&1 | Out-String)
    $code = $LASTEXITCODE
  } catch {
    $out = [string]$_.Exception.Message
    $code = -1
  }
  try { Remove-Item -Path $xmlPath -Force -ErrorAction SilentlyContinue } catch { }
  if ($code -eq 0) { return $true }
  Write-WarnMsg ('schtasks 등록 실패(' + $Name + '): ' + (($out -replace '\s+', ' ').Trim()))
  return $false
}

function Register-PickleTasks {
  param([string]$PcBridgePath, [string]$WatchdogPath)

  $userName = $env:USERNAME
  $userSid  = ''
  try {
    $current  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $userName = $current.Name
    $userSid  = $current.User.Value
  } catch { }

  $bridgeArgs   = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $PcBridgePath + '"'
  $watchdogArgs = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $WatchdogPath + '"'

  $okBridge = $false
  $okWatch  = $false

  try {
    $actB = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $bridgeArgs
    $trgB = New-ScheduledTaskTrigger -AtLogOn -User $userName
    $setB = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $TaskBridge -Action $actB -Trigger $trgB -Settings $setB -RunLevel Limited -Force -ErrorAction Stop | Out-Null
    $okBridge = $true
  } catch {
    Write-WarnMsg ('작업 등록(cmdlet) 실패 [PicklePCBridge]: ' + $_.Exception.Message)
  }

  try {
    $actW  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $watchdogArgs
    $trgW1 = New-ScheduledTaskTrigger -AtLogOn -User $userName
    $trgW2 = New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(2)) -RepetitionInterval (New-TimeSpan -Minutes 2) -RepetitionDuration (New-TimeSpan -Days 3650)
    $setW  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName $TaskWatchdog -Action $actW -Trigger @($trgW1, $trgW2) -Settings $setW -RunLevel Limited -Force -ErrorAction Stop | Out-Null
    $okWatch = $true
  } catch {
    Write-WarnMsg ('작업 등록(cmdlet) 실패 [PicklePCWatchdog]: ' + $_.Exception.Message)
  }

  if (-not $okBridge) { $okBridge = Register-TaskViaXml -Name $TaskBridge -Arguments $bridgeArgs -Kind 'bridge' -UserSid $userSid }
  if (-not $okWatch)  { $okWatch  = Register-TaskViaXml -Name $TaskWatchdog -Arguments $watchdogArgs -Kind 'watchdog' -UserSid $userSid }

  return ($okBridge -and $okWatch)
}

function Start-BridgeNow {
  param([string]$PcBridgePath, [string]$TaskName)

  try { Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue | Out-Null } catch { }

  $pids = @()
  try {
    $pids = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like '*-File*pc-bridge.ps1*' -and $_.CommandLine -notlike '*watch-bridge*' -and $_.CommandLine -notlike '*restart-bridge*' } |
      Select-Object -ExpandProperty ProcessId)
  } catch { }
  if ($pids.Count -gt 0) {
    Write-Info ('기존 브릿지 프로세스 종료: ' + ($pids -join ', '))
    foreach ($procId in $pids) {
      try { & taskkill.exe /F /PID $procId 2>&1 | Out-Null } catch { }
    }
    Wait-Ui 1000
  }

  try {
    Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    Write-Ok ('작업 시작: ' + $TaskName)
  } catch {
    Write-WarnMsg ('작업 시작 실패: ' + $_.Exception.Message)
  }
}

function Test-BridgePing {
  param([string]$Url, [string]$Token, [int]$TimeoutSec = 4)
  if (-not $Url) { return '' }
  try {
    $r = Invoke-WebRequest -Uri $Url -Headers @{ Authorization = ('Bearer ' + $Token) } -TimeoutSec $TimeoutSec -UseBasicParsing -ErrorAction Stop
    $c = ''
    try { $c = [string]$r.Content } catch { }
    if (([int]$r.StatusCode -eq 200) -and ($c -match '"ok"\s*:\s*true')) { return $c.Trim() }
  } catch { }
  return ''
}

function Set-PowerOptions {
  $cmds = @(
    @('/change', 'standby-timeout-ac', '0'),
    @('/change', 'standby-timeout-dc', '0'),
    @('/change', 'hibernate-timeout-ac', '0'),
    @('/change', 'hibernate-timeout-dc', '0')
  )
  $okCount = 0
  foreach ($c in $cmds) {
    try {
      & powercfg.exe @c 2>&1 | Out-Null
      if ($LASTEXITCODE -eq 0) { $okCount++ }
    } catch { }
  }
  if ($okCount -eq $cmds.Count) {
    Write-Ok '절전/최대절전 시간을 "안 함"으로 설정했습니다. (전원 연결/배터리 모두)'
  } else {
    Write-WarnMsg '전원 설정을 자동으로 바꾸지 못했습니다(관리자 권한 필요). 직접 확인해 주세요:'
    Write-Info '설정 > 시스템 > 전원 및 배터리 > 화면 및 절전: "절전 모드 진입: 안 함"'
    Write-Info '제어판 > 전원 옵션 > 고급 전원 관리 옵션 설정 > "다음 시간 후 최대 절전 모드: 안 함"'
  }
  Write-Info '팁: 덮개를 닫아도 꺼지지 않게 하려면 제어판 > 전원 옵션 > "덮개를 닫으면 수행할 작업: 아무 것도 안 함"'
}

# ============================================================================
#  대기/재확인 루프 (GUI 는 DoEvents 로 창이 멈추지 않게)
# ============================================================================
function Wait-LocalPing {
  param([string]$Url, [string]$Token, [int]$Attempts = 15, [int]$IntervalSec = 2)
  $raw = ''
  for ($i = 1; $i -le $Attempts; $i++) {
    Assert-UiAlive
    $raw = Test-BridgePing -Url $Url -Token $Token -TimeoutSec 4
    if ($raw) { return $raw }
    if ($i -lt $Attempts) { Wait-Ui ($IntervalSec * 1000) }
  }
  return ''
}

function Wait-PublicPing {
  param([string]$Url, [string]$Token, [int]$Attempts = 18, [int]$IntervalSec = 5)
  if (-not $Url) { return '' }
  for ($i = 1; $i -le $Attempts; $i++) {
    Assert-UiAlive
    if ($null -ne $script:Ui) {
      Set-StatusUi ('5/5 · 공개 /ping 확인 중... (' + $i + '/' + $Attempts + ')') '#2563EB'
    }
    $raw = Test-BridgePing -Url $Url -Token $Token -TimeoutSec 8
    if ($raw) { return $raw }
    if ($i -lt $Attempts) { Wait-Ui ($IntervalSec * 1000) }
  }
  return ''
}

function Wait-TailscaleLoginInteractive {
  param([string]$Ts)
  Ensure-TailscaleService
  if (Test-TailscaleRunning $Ts) {
    Write-Ok 'Tailscale에 이미 로그인되어 있습니다.'
    return $true
  }

  Write-Info 'Tailscale 로그인이 필요합니다. 브라우저가 열리면 평소 쓰는 계정(Google/Microsoft/이메일)으로 로그인해 주세요.'
  Write-Info '(자동으로 확인됩니다. 브라우저가 열리지 않으면 [🌐 Tailscale 로그인 창 열기]를 누르세요)'
  Set-StepState 4 'active' 'Tailscale 로그인 대기 중 — 브라우저에서 로그인하세요'
  Set-StatusUi '4/5 · Tailscale 로그인을 기다리는 중입니다 — 브라우저에서 로그인하세요' '#2563EB'
  Set-ActionButtons -Mode 'login'
  [void](Start-TailscaleUpAsync $Ts)

  $lastCheck = [DateTime]::MinValue
  while ($true) {
    Assert-UiAlive
    Pump-Ui
    if ($script:Ui -and $script:Ui.Recheck) {
      $script:Ui.Recheck = $false
      if (Test-TailscaleRunning $Ts) {
        Write-Ok 'Tailscale 로그인 완료!'
        return $true
      }
      Write-TailscaleStatusDiag $Ts
      Set-StatusUi '아직 Tailscale 로그인이 확인되지 않았습니다 — 브라우저 로그인 후 [재확인]을 눌러 주세요' '#B45309'
      $lastCheck = Get-Date
    }
    if (((Get-Date) - $lastCheck).TotalSeconds -ge 2) {
      $lastCheck = Get-Date
      if (Test-TailscaleRunning $Ts) {
        Write-Ok 'Tailscale 로그인 완료!'
        return $true
      }
    }
    Wait-Ui 150
  }
}

function Connect-FunnelInteractive {
  param([string]$Ts)
  $funnelOk = Start-Funnel -Ts $Ts
  if ($funnelOk) {
    Write-Ok ('Funnel 설정 완료 (https -> 127.0.0.1:' + $Port + ')')
    return $true
  }

  Write-WarnMsg 'Tailscale Funnel 설정을 확인해야 합니다.'
  Show-FunnelHelp
  Set-StepState 4 'warn' 'Funnel 설정 확인 필요 — 콘솔에서 켠 뒤 [재확인]'
  Set-StatusUi '4/5 · Funnel 설정을 확인해 주세요 — 관리 콘솔에서 켠 뒤 [재확인]' '#B45309'
  Set-ActionButtons -Mode 'funnel'

  $lastCheck = Get-Date
  while ($true) {
    Assert-UiAlive
    Pump-Ui
    if ($script:Ui -and $script:Ui.Recheck) {
      $script:Ui.Recheck = $false
      Write-Info 'Funnel 설정을 다시 확인합니다...'
      if (Start-Funnel -Ts $Ts) {
        Write-Ok ('Funnel 설정 완료 (https -> 127.0.0.1:' + $Port + ')')
        return $true
      }
      Set-StatusUi '아직 Funnel이 확인되지 않았습니다 — 관리 콘솔 설정 후 [재확인]을 눌러 주세요' '#B45309'
      $lastCheck = Get-Date
    }
    if (((Get-Date) - $lastCheck).TotalSeconds -ge 5) {
      $lastCheck = Get-Date
      if (Test-FunnelConfigured $Ts) {
        Write-Ok ('Funnel 설정 완료 (https -> 127.0.0.1:' + $Port + ')')
        return $true
      }
    }
    Wait-Ui 200
  }
}

# ============================================================================
#  메인 설치 흐름 (5단계)
# ============================================================================
function Invoke-PickleBridgeInstall {
  param([bool]$Interactive = $false)

  $utf8bom   = New-Object System.Text.UTF8Encoding($true)
  $utf8nobom = New-Object System.Text.UTF8Encoding($false)

  $res = @{
    Ok = $false
    Token = ''
    PublicBase = ''
    LocalPing = ''
    PublicPing = ''
    InfoText = ''
    Error = ''
    TaskOk = $false
    FunnelOk = $false
    Tailscale = ''
  }

  if ($Interactive) {
    Set-StatusUi '설치를 준비하고 있습니다...' '#334155'
    Set-ProgressUi 0
  }

  # ------------------------------------------------------------------ 1/5
  Set-StepState 1 'active'
  if ($Interactive) { Set-StatusUi '1/5 · 설치 폴더와 보안 토큰을 준비하는 중...' '#2563EB' }
  Write-Step '1/5. 설치 폴더 준비 및 32자리 보안 토큰 생성'

  if (-not (Test-Path $Root)) {
    New-Item -ItemType Directory -Path $Root -Force | Out-Null
    Write-Ok ('폴더 생성: ' + $Root)
  } else {
    Write-Info ('기존 폴더 있음: ' + $Root)
    $bdir = Backup-Existing $Root
    if ($bdir) { Write-Ok ('기존 설치를 백업했습니다: ' + $bdir) }
    else { Write-Info '백업할 기존 파일이 없습니다.' }
  }

  $Token = New-BridgeToken
  if (-not $Token -or $Token.Length -ne 32) { throw '보안 토큰 생성에 실패했습니다.' }
  [System.IO.File]::WriteAllText($TokenFile, $Token, $utf8nobom)
  $res.Token = $Token
  Write-Ok ('새 보안 토큰 생성 완료 (32자리 hex · ' + $Token.Substring(0, 4) + '•••••••• — 원문은 완료 화면·AI-연결정보.txt에만 표시)')
  Write-Info ('token.txt 에 저장했습니다: ' + $TokenFile)
  Write-Info '기존에 쓰던 토큰이 있었다면 이 새 토큰으로 교체됩니다.'
  Set-ProgressUi 20
  Set-StepState 1 'done' '32자리 랜덤 토큰 발급 완료 · token.txt 저장'

  # ------------------------------------------------------------------ 2/5
  Set-StepState 2 'active'
  if ($Interactive) { Set-StatusUi '2/5 · 브릿지 v2.1 엔진과 워치독을 배치하는 중...' '#2563EB' }
  Write-Step '2/5. 브릿지 v2.1 엔진 · 2분 자동복구 워치독 · 재기동 스크립트 배치'

  $pcBridgePath = Join-Path $Root 'pc-bridge.ps1'
  $watchdogPath = Join-Path $Root 'watch-bridge.ps1'
  $restartPath  = Join-Path $Root 'restart-bridge.ps1'
  $diagPath     = Join-Path $Root 'diagnose-bridge.ps1'
  $rotatePath   = Join-Path $Root 'rotate-keys.ps1'
  $batPath      = Join-Path $Root '브릿지-점검-복구.bat'

  # 내부 핸들러 here-string 의 닫는 줄(@@HERE_STRING_END@@)을 원래의 '@ 로 되돌립니다.
  # 템플릿의 기본 경로(C:\pickle-bridge)는 현재 설치 경로($Root)로 치환됩니다.
  $pcBridgeText = $PcBridgeTemplate.Replace('@@HERE_STRING_END@@', "'@").Replace('C:\pickle-bridge', $Root)
  $watchdogText = $WatchdogTemplate.Replace('C:\pickle-bridge', $Root)
  $restartText  = $RestartTemplate.Replace('C:\pickle-bridge', $Root)
  $diagText     = $DiagnoseTemplate.Replace('C:\pickle-bridge', $Root)
  $rotateText   = $RotateKeysTemplate.Replace('C:\pickle-bridge', $Root)
  $batText      = $BatTemplate.Replace('C:\pickle-bridge', $Root).Replace("`r`n", "`n").Replace("`n", "`r`n")
  if (-not $pcBridgeText.EndsWith("`n")) { $pcBridgeText += "`r`n" }
  if (-not $watchdogText.EndsWith("`n")) { $watchdogText += "`r`n" }
  if (-not $restartText.EndsWith("`n"))  { $restartText  += "`r`n" }
  if (-not $diagText.EndsWith("`n"))     { $diagText     += "`r`n" }
  if (-not $rotateText.EndsWith("`n"))   { $rotateText   += "`r`n" }
  if (-not $batText.EndsWith("`r`n"))    { $batText      += "`r`n" }

  [System.IO.File]::WriteAllText($pcBridgePath, $pcBridgeText, $utf8bom)
  [System.IO.File]::WriteAllText($watchdogPath, $watchdogText, $utf8bom)
  [System.IO.File]::WriteAllText($restartPath, $restartText, $utf8bom)
  [System.IO.File]::WriteAllText($diagPath, $diagText, $utf8bom)
  [System.IO.File]::WriteAllText($rotatePath, $rotateText, $utf8bom)
  [System.IO.File]::WriteAllText($batPath, $batText, $utf8nobom)

  Write-Ok ('pc-bridge.ps1      (v2.1 보안 강화 + CORS, ' + $pcBridgeText.Length + '자)')
  Write-Ok ('watch-bridge.ps1   (2분 워치독, ' + $watchdogText.Length + '자)')
  Write-Ok ('restart-bridge.ps1 (무중단 재기동, ' + $restartText.Length + '자)')
  Write-Ok ('diagnose-bridge.ps1 (자가진단·복구 GUI, ' + $diagText.Length + '자)')
  Write-Ok ('rotate-keys.ps1    (토큰·렌더키 교체 도구, ' + $rotateText.Length + '자)')
  Write-Ok ('브릿지-점검-복구.bat  (실행 런처)')

  $lnkPath = New-DesktopShortcut -BatPath $batPath -Dir $Root
  if ($lnkPath) { Write-Ok ('바탕화면 바로가기: ' + $lnkPath) }
  else { Write-Info '바탕화면 바로가기는 만들지 못했습니다 — 필요하면 브릿지-점검-복구.bat 를 직접 실행하세요.' }

  Set-ProgressUi 40
  Set-StepState 2 'done' 'v2.1 엔진 · 워치독 · 자가진단·복구 도구 배치 완료'

  # ------------------------------------------------------------------ 3/5
  Set-StepState 3 'active'
  if ($Interactive) { Set-StatusUi '3/5 · Windows 자동 시작 스케줄러 등록 및 브릿지 실행...' '#2563EB' }
  Write-Step '3/5. Windows 자동 시작 스케줄러 등록 & 브릿지 실행'

  $taskOk = Register-PickleTasks -PcBridgePath $pcBridgePath -WatchdogPath $watchdogPath
  $res.TaskOk = $taskOk
  if ($taskOk) {
    Write-Ok '작업 등록 완료: PicklePCBridge (로그온 시 자동 시작), PicklePCWatchdog (2분 간격)'
  } else {
    Write-WarnMsg '작업 등록이 일부 실패했습니다. 위 안내를 확인해 주세요. (브릿지 자체는 아래에서 바로 시작합니다)'
  }

  Start-BridgeNow -PcBridgePath $pcBridgePath -TaskName $TaskBridge

  $localUrl = 'http://127.0.0.1:' + $Port + '/ping'
  $localRaw = Wait-LocalPing -Url $localUrl -Token $Token -Attempts 15 -IntervalSec 2
  if (-not $localRaw) {
    Write-WarnMsg '작업 스케줄러 시작이 늦어 직접 브릿지 프로세스를 실행해 봅니다...'
    try {
      Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $pcBridgePath) -WindowStyle Hidden | Out-Null
    } catch { }
    $localRaw = Wait-LocalPing -Url $localUrl -Token $Token -Attempts 15 -IntervalSec 2
  }
  $res.LocalPing = $localRaw
  if ($localRaw) {
    Write-Ok ('로컬 /ping 정상: ' + $localRaw)
    Set-ProgressUi 60
    Set-StepState 3 'done' '스케줄러 등록 완료 · 로컬 /ping 200 OK'
  } else {
    Write-WarnMsg ('로컬 /ping 응답이 없습니다. ' + (Join-Path $Root 'bridge.log') + ' 를 확인해 주세요.')
    Set-ProgressUi 60
    Set-StepState 3 'warn' '스케줄러 등록됨 · 로컬 /ping 응답 없음 (bridge.log 확인)'
  }

  # ------------------------------------------------------------------ 4/5
  Set-StepState 4 'active'
  if ($Interactive) { Set-StatusUi '4/5 · Tailscale 설치 확인 및 로그인...' '#2563EB' }
  Write-Step '4/5. Tailscale 로그인 & 원격 터널(Funnel) 연결'

  $ts = Find-Tailscale
  if (-not $ts) {
    $ts = Install-Tailscale
  }
  if (-not $ts) {
    Write-WarnMsg 'Tailscale이 설치되어 있지 않습니다. https://tailscale.com/download/windows 에서 설치한 뒤 다시 실행해 주세요.'
    Set-StepState 4 'error' 'Tailscale 미설치 — https://tailscale.com/download/windows'
    if ($Interactive) {
      Set-StatusUi 'Tailscale를 먼저 설치해 주세요: https://tailscale.com/download/windows' '#DC2626'
      Set-ActionButtons -Mode 'download'
    }
    $res.Error = 'Tailscale not installed'
    return $res
  }
  $res.Tailscale = $ts
  Write-Ok ('Tailscale 확인: ' + $ts)

  if ($Interactive) {
    if ($null -ne $script:Ui) { $script:Ui.TailscalePath = $ts }
    $loggedIn = Wait-TailscaleLoginInteractive -Ts $ts
  } else {
    $loggedIn = Wait-TailscaleLogin -Ts $ts
  }
  if (-not $loggedIn) {
    Write-WarnMsg 'Tailscale 로그인이 아직 끝나지 않았습니다. tailscale up 으로 로그인한 뒤 다시 실행해 주세요.'
    Set-StepState 4 'warn' 'Tailscale 로그인 미완료 — tailscale up 후 재실행'
    if ($Interactive) { Set-StatusUi 'Tailscale 로그인이 완료되지 않았습니다' '#B45309' }
    $res.Error = 'Tailscale login incomplete'
    return $res
  }

  if ($Interactive) {
    $funnelOk = Connect-FunnelInteractive -Ts $ts
  } else {
    $funnelOk = Start-Funnel -Ts $ts
    if (-not $funnelOk) {
      Write-WarnMsg 'Tailscale Funnel 설정을 확인해야 합니다.'
      Show-FunnelHelp
    } else {
      Write-Ok ('Funnel 설정 완료 (https -> 127.0.0.1:' + $Port + ')')
    }
  }
  $res.FunnelOk = $funnelOk

  $publicBase = Get-PublicBase -Ts $ts
  if ($publicBase) {
    $publicBase = $publicBase.TrimEnd('/')
    [System.IO.File]::WriteAllText($UrlFile, $publicBase, $utf8nobom)
    $res.PublicBase = $publicBase
    Write-Ok ('공개 주소 확인: ' + $publicBase)
    Set-ProgressUi 80
    Set-StepState 4 'done' ('Funnel 연결 완료 · ' + $publicBase)
  } else {
    Write-WarnMsg '공개 주소(https://<이름>.ts.net)를 읽지 못했습니다. tailscale funnel status 를 확인해 주세요.'
    Set-ProgressUi 80
    Set-StepState 4 'warn' 'Funnel/공개 주소를 확인하지 못했습니다'
  }
  if ($Interactive) { Set-ActionButtons -Mode 'busy' }

  # ------------------------------------------------------------------ 5/5
  Set-StepState 5 'active'
  if ($Interactive) { Set-StatusUi '5/5 · 연결 테스트(/ping) 및 마무리...' '#2563EB' }
  Write-Step '5/5. 연결 테스트(/ping) 및 완료'

  $publicUrl = ''
  if ($res.PublicBase) { $publicUrl = $res.PublicBase + '/ping' }
  $publicRaw = ''
  if ($publicUrl) {
    $publicRaw = Wait-PublicPing -Url $publicUrl -Token $Token -Attempts 18 -IntervalSec 5
  }
  $res.PublicPing = $publicRaw
  if ($publicRaw) { Write-Ok ('공개 /ping 정상: ' + $publicRaw) }
  elseif ($publicUrl) { Write-WarnMsg '공개 /ping 응답이 아직 없습니다. (Funnel/HTTPS 인증서 반영에 1~2분 걸릴 수 있습니다. 잠시 뒤 다시 확인하세요)' }

  Set-PowerOptions

  # ---------------------------------------------------------- 접속 정보 저장/출력
  $now = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
  if ($res.LocalPing) { $localLine = 'HTTP 200 ' + $res.LocalPing }
  else { $localLine = '(응답 없음 - ' + (Join-Path $Root 'bridge.log') + ' 확인 필요)' }
  if ($res.PublicPing) { $publicLine = 'HTTP 200 ' + $res.PublicPing }
  else { $publicLine = '(응답 없음 - 1~2분 뒤 다시 확인해 보세요)' }
  if ($res.PublicBase) { $urlShow = $res.PublicBase }
  else { $urlShow = '(공개 주소를 읽지 못했습니다. tailscale funnel status 확인 필요)' }

  $info = @()
  $info += '[Pickle PC Bridge 접속 정보]'
  $info += '생성 시각: ' + $now
  $info += 'PC 이름: ' + $env:COMPUTERNAME
  $info += ''
  $info += '1) 접속 주소 (URL)'
  $info += $urlShow
  $info += ''
  $info += '2) 인증 토큰 (Bearer)'
  $info += $Token
  $info += ''
  $info += '3) 사용 방법 (AI에게 그대로 전달)'
  $info += '   - 헤더: Authorization: Bearer ' + $Token
  $info += '   - GET  ' + $urlShow + '/ping   (상태 확인, 응답 예: {"ok":true,...})'
  $info += '   - GET  ' + $urlShow + '/lock   (현재 잠금 점유자/시작 시각/명령 미리보기)'
  $info += '   - POST ' + $urlShow + '/exec   (PowerShell 실행)'
  $info += '       본문(JSON) 예: {"cmd":"Get-Date","owner":"내AI이름","timeout":180}'
  $info += '       선택 필드: "owner":"<AI이름>", "timeout":초(최대 900), "waitSec":초, "nolock":true(단순 조회만)'
  $info += '   - 여러 AI가 함께 쓸 때는 owner를 서로 다르게 적어 주세요.'
  $info += '     브릿지가 자동으로 한 작업씩 순서대로 실행합니다. (대기 초과 시 HTTP 503 busy)'
  $info += '   - Edge·카카오톡·파일 쓰기 작업에는 "nolock"을 쓰지 마세요.'
  $info += ''
  $info += '4) /ping 자가 테스트 결과'
  $info += '   - 로컬: ' + $localLine
  $info += '   - 공개: ' + $publicLine
  $infoText = ($info -join "`r`n")
  $res.InfoText = $infoText

  try {
    [System.IO.File]::WriteAllText($InfoFile, $infoText, $utf8bom)
  } catch {
    Write-WarnMsg ('AI-연결정보.txt 저장 실패: ' + $_.Exception.Message)
  }

  Set-ProgressUi 100
  if ($publicRaw) {
    Set-StepState 5 'done' '공개 /ping 200 OK · AI-연결정보.txt 저장 완료'
  } else {
    Set-StepState 5 'warn' 'AI-연결정보.txt 저장 완료 · 공개 /ping 재확인 필요'
  }
  $res.Ok = $true

  Write-Host ''
  Write-Host '==============================================================' -ForegroundColor Green
  Write-Host '  설치 완료! 아래 내용을 복사해서 AI에게 그대로 전달하세요.' -ForegroundColor Green
  Write-Host '==============================================================' -ForegroundColor Green
  Write-Host ''
  Write-Host $infoText
  Write-Host ''
  Write-Host '==============================================================' -ForegroundColor Green
  Write-Host ('  저장 위치: ' + $InfoFile)
  Write-Host ''
  Write-Host '  [나중에 다시 확인할 때]'
  Write-Host '    tailscale funnel status'
  Write-Host ('    Get-Content ' + (Join-Path $Root 'watchdog.log') + ' -Tail 20')
  Write-Host '    (재설치·토큰 재발급: 이 스크립트를 다시 실행)'

  return $res
}

# ============================================================================
#  GUI (Windows Forms) - Windows 에서만 사용. -Headless 에서는 호출되지 않음
# ============================================================================
# 이모지(📋·🔄·🌐 …)는 맑은 고딕에 없어 ▯ 로 보일 수 있습니다.
# 버튼 글꼴만 'Segoe UI Emoji' 로 바꾸면 이모지와 한글이 함께 표시됩니다.
function Set-ButtonEmoji {
  param($Button, [string]$Size = '')
  if ($null -eq $Button) { return }
  try {
    $pt = [float]$Button.Font.Size
    if ($Size) { try { $pt = [float]$Size } catch { } }
    $Button.Font = New-Object System.Drawing.Font('Segoe UI Emoji', $pt, [System.Drawing.FontStyle]::Bold)
    # 이모지는 GDI+ 로 그려야 글자가 보이므로 이 버튼만 GDI+ 렌더링을 씁니다.
    $Button.UseCompatibleTextRendering = $true
  } catch { }
}

function New-UiButton {
  param(
    [string]$Text,
    [int]$X,
    [int]$Y,
    [int]$W,
    [int]$H,
    [string]$Back = '#2563EB',
    [string]$Fore = '#FFFFFF',
    [double]$Size = 10.5,
    [bool]$Bold = $true
  )
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $Text
  $b.Location = New-Object System.Drawing.Point($X, $Y)
  $b.Size = New-Object System.Drawing.Size($W, $H)
  $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
  $b.FlatAppearance.BorderSize = 0
  $b.BackColor = Get-UiColor $Back
  $b.ForeColor = Get-UiColor $Fore
  $b.FlatAppearance.MouseOverBackColor = Get-UiColor $Back
  $b.FlatAppearance.MouseDownBackColor = Get-UiColor $Back
  if ($Bold) { $b.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]$Size, [System.Drawing.FontStyle]::Bold) }
  else { $b.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]$Size, [System.Drawing.FontStyle]::Regular) }
  $b.Cursor = [System.Windows.Forms.Cursors]::Hand
  $b.UseVisualStyleBackColor = $false
  return $b
}

function Copy-TextToClipboard {
  param([string]$Text)
  if ([string]::IsNullOrEmpty($Text)) { return $false }
  try {
    [System.Windows.Forms.Clipboard]::SetText($Text)
    return $true
  } catch { }
  try {
    Set-Clipboard -Value $Text -ErrorAction Stop
    return $true
  } catch { }
  try {
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Text))
    $cmd = "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Clipboard]::SetText([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('" + $b64 + "')))"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmd))
    & powershell.exe -NoProfile -Sta -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { return $true }
  } catch { }
  return $false
}

function Set-ActionButtons {
  param([string]$Mode)
  if ($null -eq $script:Ui) { return }
  $ui = $script:Ui
  $ui.ActionMode = $Mode
  try {
    switch ($Mode) {
      'login' {
        $ui.BtnPrimary.Text = '🌐 Tailscale 로그인 창 열기'
        Set-ButtonEmoji $ui.BtnPrimary
        $ui.BtnPrimary.BackColor = Get-UiColor '#2563EB'
        $ui.BtnPrimary.Visible = $true; $ui.BtnPrimary.Enabled = $true
        $ui.BtnSecondary.Text = '🔄 재확인'
        Set-ButtonEmoji $ui.BtnSecondary
        $ui.BtnSecondary.Visible = $true; $ui.BtnSecondary.Enabled = $true
      }
      'funnel' {
        $ui.BtnPrimary.Text = '🌐 Tailscale 관리 콘솔 열기'
        Set-ButtonEmoji $ui.BtnPrimary
        $ui.BtnPrimary.BackColor = Get-UiColor '#2563EB'
        $ui.BtnPrimary.Visible = $true; $ui.BtnPrimary.Enabled = $true
        $ui.BtnSecondary.Text = '🔄 재확인'
        Set-ButtonEmoji $ui.BtnSecondary
        $ui.BtnSecondary.Visible = $true; $ui.BtnSecondary.Enabled = $true
      }
      'download' {
        $ui.BtnPrimary.Text = '⬇ Tailscale 다운로드 페이지 열기'
        Set-ButtonEmoji $ui.BtnPrimary
        $ui.BtnPrimary.BackColor = Get-UiColor '#2563EB'
        $ui.BtnPrimary.Visible = $true; $ui.BtnPrimary.Enabled = $true
        $ui.BtnSecondary.Visible = $false
      }
      'openinfo' {
        $ui.BtnPrimary.Visible = $false
        $ui.BtnSecondary.Text = '📄 AI-연결정보.txt 열기'
        Set-ButtonEmoji $ui.BtnSecondary
        $ui.BtnSecondary.Visible = $true; $ui.BtnSecondary.Enabled = $true
      }
      'failed' {
        $ui.BtnPrimary.Visible = $false
        $ui.BtnSecondary.Visible = $false
      }
      default {
        $ui.BtnPrimary.Text = '⏳ 설치 진행 중...'
        Set-ButtonEmoji $ui.BtnPrimary
        $ui.BtnPrimary.Visible = $true; $ui.BtnPrimary.Enabled = $false
        $ui.BtnSecondary.Visible = $false
      }
    }
    $ui.BtnClose.Visible = $true
    $ui.BtnClose.Enabled = $true
    Pump-Ui
  } catch { }
}

function Show-CompletionUi {
  param($Result)
  if ($null -eq $script:Ui) { return }
  try {
    $ui = $script:Ui
    $ui.StepsHost.Visible = $false
    $ui.LogLabel.Visible = $false
    $ui.LogToggle.Visible = $false
    $ui.LogBox.Visible = $false
    $ui.CompletePanel.Visible = $true
    $ui.CompletePanel.BringToFront()

    $urlShow = [string]$Result.PublicBase
    if (-not $urlShow) { $urlShow = '(공개 주소를 확인하지 못했습니다 — tailscale funnel status 확인 필요)' }
    $ui.UrlBox.Text = $urlShow
    $ui.TokenBox.Text = [string]$Result.Token

    if ($Result.LocalPing) {
      $ui.BadgeLocal.Text = '✓ 로컬 /ping 200 OK'
      $ui.BadgeLocal.BackColor = Get-UiColor '#16A34A'
    } else {
      $ui.BadgeLocal.Text = '! 로컬 /ping 확인 필요'
      $ui.BadgeLocal.BackColor = Get-UiColor '#D97706'
    }
    if ($Result.PublicPing) {
      $ui.BadgePublic.Text = '✓ 공개 /ping 200 OK'
      $ui.BadgePublic.BackColor = Get-UiColor '#16A34A'
    } else {
      $ui.BadgePublic.Text = '! 공개 /ping 확인 대기'
      $ui.BadgePublic.BackColor = Get-UiColor '#D97706'
    }
    if ($Result.FunnelOk -and $Result.PublicBase) {
      $ui.BadgeFunnel.Text = '✓ 연결 완료 · Funnel 정상'
      $ui.BadgeFunnel.BackColor = Get-UiColor '#16A34A'
    } else {
      $ui.BadgeFunnel.Text = '! Funnel 확인 필요'
      $ui.BadgeFunnel.BackColor = Get-UiColor '#D97706'
    }

    $ui.InfoText = [string]$Result.InfoText
    $ui.CopyFeedback.Text = ''
    $ui.CopyButton.Text = $script:CopyButtonText
    $ui.CopyButton.Enabled = $true
    $ui.SavedPathLabel.Text = '저장 위치: ' + $InfoFile

    Set-ActionButtons -Mode 'openinfo'
    Set-StatusUi '설치 완료 — 아래 초록색 [접속 정보 복사] 버튼을 눌러 AI에게 전달하세요' '#16A34A'
    Set-ProgressUi 100
    Pump-Ui
  } catch { }
}

function Build-InstallerUi {
  try { [void][System.Reflection.Assembly]::LoadWithPartialName('System.Windows.Forms') } catch { }
  try { [void][System.Reflection.Assembly]::LoadWithPartialName('System.Drawing') } catch { }
  try { [System.Windows.Forms.Application]::EnableVisualStyles() } catch { }

  $script:UiClosed = $false
  $script:Ui = $null
  $ui = @{}

  $form = New-Object System.Windows.Forms.Form
  $form.Text = 'BuilderStudioLab · Pickle PC Bridge 설치'
  $form.ClientSize = New-Object System.Drawing.Size(820, 640)
  $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
  $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
  $form.MaximizeBox = $false
  $form.BackColor = Get-UiColor '#F1F5F9'
  $form.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.0)
  $form.Add_FormClosing({ param($s, $e) $script:UiClosed = $true })
  $ui.Form = $form

  # ---------- Header ----------
  $header = New-Object System.Windows.Forms.Panel
  $header.Location = New-Object System.Drawing.Point(0, 0)
  $header.Size = New-Object System.Drawing.Size(820, 96)
  $header.BackColor = Get-UiColor '#0F172A'
  $form.Controls.Add($header)

  $accent = New-Object System.Windows.Forms.Panel
  $accent.Location = New-Object System.Drawing.Point(0, 93)
  $accent.Size = New-Object System.Drawing.Size(820, 3)
  $accent.BackColor = Get-UiColor '#22C55E'
  $form.Controls.Add($accent)

  $lblTitle = New-Object System.Windows.Forms.Label
  $lblTitle.Text = 'BuilderStudioLab · 내 PC 원격 AI 브릿지 설치'
  $lblTitle.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]16.5, [System.Drawing.FontStyle]::Bold)
  $lblTitle.ForeColor = [System.Drawing.Color]::White
  $lblTitle.BackColor = [System.Drawing.Color]::Transparent
  $lblTitle.AutoSize = $true
  $lblTitle.Location = New-Object System.Drawing.Point(30, 16)
  $header.Controls.Add($lblTitle)

  $lblSub = New-Object System.Windows.Forms.Label
  $lblSub.Text = '3분 만에 내 PC를 AI와 안전하게 연결합니다'
  $lblSub.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]10.5)
  $lblSub.ForeColor = Get-UiColor '#CBD5E1'
  $lblSub.BackColor = [System.Drawing.Color]::Transparent
  $lblSub.AutoSize = $true
  $lblSub.Location = New-Object System.Drawing.Point(32, 57)
  $header.Controls.Add($lblSub)

  $lblVer = New-Object System.Windows.Forms.Label
  $lblVer.Text = 'Windows 10 / 11 · v2.1'
  $lblVer.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5)
  $lblVer.ForeColor = Get-UiColor '#94A3B8'
  $lblVer.BackColor = [System.Drawing.Color]::Transparent
  $lblVer.Size = New-Object System.Drawing.Size(200, 20)
  $lblVer.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
  $lblVer.Location = New-Object System.Drawing.Point(590, 57)
  $header.Controls.Add($lblVer)

  # ---------- Progress ----------
  $barBg = New-Object System.Windows.Forms.Panel
  $barBg.Location = New-Object System.Drawing.Point(30, 112)
  $barBg.Size = New-Object System.Drawing.Size(700, 14)
  $barBg.BackColor = Get-UiColor '#E2E8F0'
  $form.Controls.Add($barBg)

  $barFill = New-Object System.Windows.Forms.Panel
  $barFill.Location = New-Object System.Drawing.Point(0, 0)
  $barFill.Size = New-Object System.Drawing.Size(0, 14)
  $barFill.BackColor = Get-UiColor '#2563EB'
  $barBg.Controls.Add($barFill)

  $lblPct = New-Object System.Windows.Forms.Label
  $lblPct.Text = '0%'
  $lblPct.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]10.5, [System.Drawing.FontStyle]::Bold)
  $lblPct.ForeColor = Get-UiColor '#0F172A'
  $lblPct.Size = New-Object System.Drawing.Size(54, 22)
  $lblPct.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
  $lblPct.Location = New-Object System.Drawing.Point(736, 108)
  $form.Controls.Add($lblPct)

  $lblStatus = New-Object System.Windows.Forms.Label
  $lblStatus.Text = '설치를 준비하고 있습니다...'
  $lblStatus.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.5, [System.Drawing.FontStyle]::Bold)
  $lblStatus.ForeColor = Get-UiColor '#334155'
  $lblStatus.Size = New-Object System.Drawing.Size(760, 22)
  $lblStatus.Location = New-Object System.Drawing.Point(30, 131)
  $form.Controls.Add($lblStatus)

  $ui.BarFill = $barFill
  $ui.BarWidth = 700
  $ui.PercentLabel = $lblPct
  $ui.StatusLabel = $lblStatus

  # ---------- 5단계 체크리스트 ----------
  $stepsHost = New-Object System.Windows.Forms.Panel
  $stepsHost.Location = New-Object System.Drawing.Point(30, 158)
  $stepsHost.Size = New-Object System.Drawing.Size(760, 220)
  $stepsHost.BackColor = Get-UiColor '#F1F5F9'
  $form.Controls.Add($stepsHost)
  $ui.StepsHost = $stepsHost

  $stepDefs = @(
    @{ Title = '설치 폴더·보안 토큰 생성'; Detail = 'C:\pickle-bridge 폴더 준비 + 32자리 랜덤 토큰' },
    @{ Title = '브릿지 v2.1 엔진 & 2분 자동복구 워치독 배치'; Detail = 'pc-bridge.ps1 v2.1 · watch-bridge.ps1 · restart-bridge.ps1' },
    @{ Title = 'Windows 자동 시작 스케줄러 등록 & 실행'; Detail = 'PicklePCBridge(로그온 자동 시작) · PicklePCWatchdog(2분 간격)' },
    @{ Title = 'Tailscale 로그인 & 원격 터널(Funnel) 연결'; Detail = '내 PC 전용 HTTPS 주소(https://<이름>.ts.net) 만들기' },
    @{ Title = '연결 테스트(/ping) 및 완료!'; Detail = '공개 주소 /ping 응답 확인 후 AI 연결 정보 생성' }
  )

  $stepIcons = @()
  $stepTitles = @()
  $stepDetails = @()
  $stepChips = @()
  for ($i = 0; $i -lt 5; $i++) {
    $row = New-Object System.Windows.Forms.Panel
    $row.Location = New-Object System.Drawing.Point(0, ($i * 44))
    $row.Size = New-Object System.Drawing.Size(760, 40)
    $row.BackColor = [System.Drawing.Color]::White
    $stepsHost.Controls.Add($row)

    $icon = New-Object System.Windows.Forms.Label
    $icon.Text = '○'
    $icon.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]12.5, [System.Drawing.FontStyle]::Bold)
    $icon.ForeColor = Get-UiColor '#94A3B8'
    $icon.BackColor = [System.Drawing.Color]::White
    $icon.Size = New-Object System.Drawing.Size(28, 28)
    $icon.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $icon.Location = New-Object System.Drawing.Point(8, 6)
    $row.Controls.Add($icon)

    $ttl = New-Object System.Windows.Forms.Label
    $ttl.Text = ('{0}. {1}' -f ($i + 1), $stepDefs[$i].Title)
    $ttl.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.5, [System.Drawing.FontStyle]::Bold)
    $ttl.ForeColor = Get-UiColor '#475569'
    $ttl.BackColor = [System.Drawing.Color]::White
    $ttl.AutoSize = $true
    $ttl.Location = New-Object System.Drawing.Point(40, 2)
    $row.Controls.Add($ttl)

    $det = New-Object System.Windows.Forms.Label
    $det.Text = $stepDefs[$i].Detail
    $det.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.0)
    $det.ForeColor = Get-UiColor '#64748B'
    $det.BackColor = [System.Drawing.Color]::White
    $det.AutoSize = $true
    $det.Location = New-Object System.Drawing.Point(40, 21)
    $row.Controls.Add($det)

    $chip = New-Object System.Windows.Forms.Label
    $chip.Text = '대기'
    $chip.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
    $chip.ForeColor = Get-UiColor '#94A3B8'
    $chip.BackColor = [System.Drawing.Color]::White
    $chip.Size = New-Object System.Drawing.Size(96, 22)
    $chip.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $chip.Location = New-Object System.Drawing.Point(652, 9)
    $row.Controls.Add($chip)

    $stepIcons += $icon
    $stepTitles += $ttl
    $stepDetails += $det
    $stepChips += $chip
  }
  $ui.StepIcons = $stepIcons
  $ui.StepTitles = $stepTitles
  $ui.StepDetails = $stepDetails
  $ui.StepChips = $stepChips

  # ---------- 상태 로그 (접이식) ----------
  $lblLog = New-Object System.Windows.Forms.Label
  $lblLog.Text = '상태 로그'
  $lblLog.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $lblLog.ForeColor = Get-UiColor '#64748B'
  $lblLog.AutoSize = $true
  $lblLog.Location = New-Object System.Drawing.Point(30, 386)
  $form.Controls.Add($lblLog)
  $ui.LogLabel = $lblLog

  $btnLogToggle = New-Object System.Windows.Forms.Button
  $btnLogToggle.Text = '상태 로그 접기 ▼'
  $btnLogToggle.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.0)
  $btnLogToggle.ForeColor = Get-UiColor '#475569'
  $btnLogToggle.BackColor = Get-UiColor '#F1F5F9'
  $btnLogToggle.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
  $btnLogToggle.FlatAppearance.BorderSize = 0
  $btnLogToggle.Size = New-Object System.Drawing.Size(110, 22)
  $btnLogToggle.Location = New-Object System.Drawing.Point(680, 384)
  $btnLogToggle.Cursor = [System.Windows.Forms.Cursors]::Hand
  $btnLogToggle.Add_Click({
    try {
      $box = $script:Ui.LogBox
      $box.Visible = -not $box.Visible
      if ($box.Visible) { $script:Ui.LogToggle.Text = '상태 로그 접기 ▼' }
      else { $script:Ui.LogToggle.Text = '상태 로그 펼치기 ▲' }
    } catch { }
  })
  $form.Controls.Add($btnLogToggle)
  $ui.LogToggle = $btnLogToggle

  $logBox = New-Object System.Windows.Forms.TextBox
  $logBox.Multiline = $true
  $logBox.ReadOnly = $true
  $logBox.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
  $logBox.BackColor = Get-UiColor '#0B1220'
  $logBox.ForeColor = Get-UiColor '#CBD5E1'
  $logBox.Font = New-Object System.Drawing.Font('Consolas', [float]8.5)
  $logBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
  $logBox.WordWrap = $true
  $logBox.Location = New-Object System.Drawing.Point(30, 408)
  $logBox.Size = New-Object System.Drawing.Size(760, 126)
  $form.Controls.Add($logBox)
  $ui.LogBox = $logBox

  # ---------- 완료 화면 (설치 중에는 숨김) ----------
  $complete = New-Object System.Windows.Forms.Panel
  $complete.Location = New-Object System.Drawing.Point(30, 158)
  $complete.Size = New-Object System.Drawing.Size(760, 376)
  $complete.BackColor = [System.Drawing.Color]::White
  $complete.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
  $complete.Visible = $false
  $form.Controls.Add($complete)
  $complete.BringToFront()
  $ui.CompletePanel = $complete

  $lblDone = New-Object System.Windows.Forms.Label
  $lblDone.Text = '✓ 설치 완료!'
  $lblDone.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]19.0, [System.Drawing.FontStyle]::Bold)
  $lblDone.ForeColor = Get-UiColor '#16A34A'
  $lblDone.BackColor = [System.Drawing.Color]::White
  $lblDone.AutoSize = $true
  $lblDone.Location = New-Object System.Drawing.Point(24, 12)
  $complete.Controls.Add($lblDone)

  $lblDoneSub = New-Object System.Windows.Forms.Label
  $lblDoneSub.Text = '아래 초록색 [접속 정보 복사] 버튼을 누르면 AI에게 전달할 연결 정보가 한 번에 복사됩니다.'
  $lblDoneSub.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.5)
  $lblDoneSub.ForeColor = Get-UiColor '#475569'
  $lblDoneSub.BackColor = [System.Drawing.Color]::White
  $lblDoneSub.AutoSize = $true
  $lblDoneSub.Location = New-Object System.Drawing.Point(26, 52)
  $complete.Controls.Add($lblDoneSub)

  $lblUrl = New-Object System.Windows.Forms.Label
  $lblUrl.Text = '접속 주소 (URL)'
  $lblUrl.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $lblUrl.ForeColor = Get-UiColor '#64748B'
  $lblUrl.AutoSize = $true
  $lblUrl.Location = New-Object System.Drawing.Point(26, 82)
  $complete.Controls.Add($lblUrl)

  $urlBox = New-Object System.Windows.Forms.TextBox
  $urlBox.ReadOnly = $true
  $urlBox.Font = New-Object System.Drawing.Font('Consolas', [float]11.0)
  $urlBox.BackColor = Get-UiColor '#F8FAFC'
  $urlBox.ForeColor = Get-UiColor '#0F172A'
  $urlBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
  $urlBox.Location = New-Object System.Drawing.Point(26, 102)
  $urlBox.Size = New-Object System.Drawing.Size(706, 28)
  $complete.Controls.Add($urlBox)
  $ui.UrlBox = $urlBox

  $lblTok = New-Object System.Windows.Forms.Label
  $lblTok.Text = '인증 토큰 (Bearer)'
  $lblTok.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $lblTok.ForeColor = Get-UiColor '#64748B'
  $lblTok.AutoSize = $true
  $lblTok.Location = New-Object System.Drawing.Point(26, 138)
  $complete.Controls.Add($lblTok)

  $tokBox = New-Object System.Windows.Forms.TextBox
  $tokBox.ReadOnly = $true
  $tokBox.Font = New-Object System.Drawing.Font('Consolas', [float]11.0)
  $tokBox.BackColor = Get-UiColor '#F8FAFC'
  $tokBox.ForeColor = Get-UiColor '#0F172A'
  $tokBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
  $tokBox.Location = New-Object System.Drawing.Point(26, 158)
  $tokBox.Size = New-Object System.Drawing.Size(706, 28)
  $complete.Controls.Add($tokBox)
  $ui.TokenBox = $tokBox

  $badgeLocal = New-Object System.Windows.Forms.Label
  $badgeLocal.Text = '✓ 로컬 /ping 200 OK'
  $badgeLocal.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $badgeLocal.ForeColor = [System.Drawing.Color]::White
  $badgeLocal.BackColor = Get-UiColor '#16A34A'
  $badgeLocal.Size = New-Object System.Drawing.Size(178, 26)
  $badgeLocal.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
  $badgeLocal.Location = New-Object System.Drawing.Point(26, 196)
  $complete.Controls.Add($badgeLocal)
  $ui.BadgeLocal = $badgeLocal

  $badgePublic = New-Object System.Windows.Forms.Label
  $badgePublic.Text = '✓ 공개 /ping 200 OK'
  $badgePublic.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $badgePublic.ForeColor = [System.Drawing.Color]::White
  $badgePublic.BackColor = Get-UiColor '#16A34A'
  $badgePublic.Size = New-Object System.Drawing.Size(196, 26)
  $badgePublic.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
  $badgePublic.Location = New-Object System.Drawing.Point(214, 196)
  $complete.Controls.Add($badgePublic)
  $ui.BadgePublic = $badgePublic

  $badgeFunnel = New-Object System.Windows.Forms.Label
  $badgeFunnel.Text = '✓ 연결 완료 · Funnel 정상'
  $badgeFunnel.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $badgeFunnel.ForeColor = [System.Drawing.Color]::White
  $badgeFunnel.BackColor = Get-UiColor '#16A34A'
  $badgeFunnel.Size = New-Object System.Drawing.Size(200, 26)
  $badgeFunnel.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
  $badgeFunnel.Location = New-Object System.Drawing.Point(420, 196)
  $complete.Controls.Add($badgeFunnel)
  $ui.BadgeFunnel = $badgeFunnel

  $copyBtn = New-Object System.Windows.Forms.Button
  $copyBtn.Text = $script:CopyButtonText
  $copyBtn.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]15.0, [System.Drawing.FontStyle]::Bold)
  $copyBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
  $copyBtn.FlatAppearance.BorderSize = 3
  $copyBtn.FlatAppearance.BorderColor = Get-UiColor '#14532D'
  $copyBtn.FlatAppearance.MouseOverBackColor = Get-UiColor '#15803D'
  $copyBtn.FlatAppearance.MouseDownBackColor = Get-UiColor '#166534'
  $copyBtn.BackColor = Get-UiColor '#16A34A'
  $copyBtn.ForeColor = [System.Drawing.Color]::White
  $copyBtn.Cursor = [System.Windows.Forms.Cursors]::Hand
  $copyBtn.UseVisualStyleBackColor = $false
  $copyBtn.Location = New-Object System.Drawing.Point(26, 228)
  $copyBtn.Size = New-Object System.Drawing.Size(706, 60)
  $copyBtn.Add_Click({
    try {
      $ui = $script:Ui
      $text = [string]$ui.InfoText
      $ok = Copy-TextToClipboard $text
      if ($ok) {
        $ui.CopyFeedback.Text = '✓ 복사 완료! AI 채팅창에 붙여넣으세요.'
        $ui.CopyFeedback.ForeColor = Get-UiColor '#16A34A'
        $ui.CopyButton.Text = '✓ 복사 완료!'
        if ($null -eq $ui.CopyResetTimer) {
          $t = New-Object System.Windows.Forms.Timer
          $t.Interval = 2200
          $t.Add_Tick({
            try {
              $script:Ui.CopyResetTimer.Stop()
              $script:Ui.CopyButton.Text = $script:CopyButtonText
            } catch { }
          })
          $ui.CopyResetTimer = $t
        }
        $ui.CopyResetTimer.Stop()
        $ui.CopyResetTimer.Start()
        Pump-Ui
      } else {
        $ui.CopyFeedback.Text = '! 클립보드 복사에 실패했습니다 — AI-연결정보.txt 를 열어 직접 복사해 주세요.'
        $ui.CopyFeedback.ForeColor = Get-UiColor '#DC2626'
      }
    } catch { }
  })
  $complete.Controls.Add($copyBtn)
  Set-ButtonEmoji $copyBtn '15'
  $ui.CopyButton = $copyBtn

  $copyFb = New-Object System.Windows.Forms.Label
  $copyFb.Text = ''
  $copyFb.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]10.0, [System.Drawing.FontStyle]::Bold)
  $copyFb.ForeColor = Get-UiColor '#16A34A'
  $copyFb.BackColor = [System.Drawing.Color]::White
  $copyFb.Size = New-Object System.Drawing.Size(706, 24)
  $copyFb.Location = New-Object System.Drawing.Point(26, 290)
  $complete.Controls.Add($copyFb)
  $ui.CopyFeedback = $copyFb

  $savedPath = New-Object System.Windows.Forms.Label
  $savedPath.Text = '저장 위치: ' + $InfoFile
  $savedPath.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5)
  $savedPath.ForeColor = Get-UiColor '#64748B'
  $savedPath.BackColor = [System.Drawing.Color]::White
  $savedPath.Size = New-Object System.Drawing.Size(706, 18)
  $savedPath.Location = New-Object System.Drawing.Point(26, 318)
  $complete.Controls.Add($savedPath)
  $ui.SavedPathLabel = $savedPath

  $lblNote = New-Object System.Windows.Forms.Label
  $lblNote.Text = '사용 방법·엔드포인트 설명이 포함된 전체 연결 정보가 복사됩니다. 같은 내용은 위 경로의 AI-연결정보.txt 에도 저장됩니다.'
  $lblNote.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5)
  $lblNote.ForeColor = Get-UiColor '#64748B'
  $lblNote.BackColor = [System.Drawing.Color]::White
  $lblNote.Size = New-Object System.Drawing.Size(706, 20)
  $lblNote.Location = New-Object System.Drawing.Point(26, 340)
  $complete.Controls.Add($lblNote)

  # ---------- 하단 버튼 영역 ----------
  $footer = New-Object System.Windows.Forms.Panel
  $footer.Location = New-Object System.Drawing.Point(0, 548)
  $footer.Size = New-Object System.Drawing.Size(820, 92)
  $footer.BackColor = [System.Drawing.Color]::White
  $form.Controls.Add($footer)

  $footerLine = New-Object System.Windows.Forms.Panel
  $footerLine.Location = New-Object System.Drawing.Point(0, 0)
  $footerLine.Size = New-Object System.Drawing.Size(820, 1)
  $footerLine.BackColor = Get-UiColor '#E2E8F0'
  $footer.Controls.Add($footerLine)

  $btnPrimary = New-UiButton -Text '⏳ 설치 진행 중...' -X 30 -Y 24 -W 300 -H 44 -Back '#2563EB' -Fore '#FFFFFF' -Size 10.5
  Set-ButtonEmoji $btnPrimary '10.5'
  $btnPrimary.Enabled = $false
  $btnPrimary.Add_Click({
    try {
      $mode = [string]$script:Ui.ActionMode
      if ($mode -eq 'login') {
        $ts = [string]$script:Ui.TailscalePath
        if ($ts) { [void](Start-TailscaleUpAsync $ts) }
        Write-Info '브라우저에서 Tailscale 로그인을 완료해 주세요. (로그인되면 자동으로 다음 단계로 넘어갑니다)'
        Set-StatusUi '4/5 · 브라우저에서 Tailscale 로그인을 완료하세요' '#2563EB'
      } elseif ($mode -eq 'funnel') {
        try { Start-Process 'https://login.tailscale.com/admin' | Out-Null } catch { }
        Show-FunnelHelp
        Set-StatusUi '4/5 · Tailscale 관리 콘솔에서 Funnel을 켠 뒤 [재확인]을 눌러 주세요' '#B45309'
      } elseif ($mode -eq 'download') {
        try { Start-Process 'https://tailscale.com/download/windows' | Out-Null } catch { }
        Set-StatusUi 'Tailscale 설치 후 이 스크립트를 다시 실행해 주세요' '#B45309'
      }
    } catch { }
  })
  $footer.Controls.Add($btnPrimary)
  $ui.BtnPrimary = $btnPrimary

  $btnSecondary = New-UiButton -Text '🔄 재확인' -X 340 -Y 24 -W 170 -H 44 -Back '#E2E8F0' -Fore '#0F172A' -Size 10.0
  Set-ButtonEmoji $btnSecondary '10'
  $btnSecondary.Visible = $false
  $btnSecondary.Add_Click({
    try {
      $mode = [string]$script:Ui.ActionMode
      if ($mode -eq 'login' -or $mode -eq 'funnel') {
        $script:Ui.Recheck = $true
        Set-StatusUi '로그인·터널 상태를 다시 확인하는 중...' '#2563EB'
      } elseif ($mode -eq 'openinfo') {
        try {
          if (Test-Path $InfoFile) {
            Start-Process 'notepad.exe' -ArgumentList ('"' + $InfoFile + '"') | Out-Null
          }
        } catch { }
      }
    } catch { }
  })
  $footer.Controls.Add($btnSecondary)
  $ui.BtnSecondary = $btnSecondary

  $btnClose = New-UiButton -Text '닫기' -X 670 -Y 24 -W 120 -H 44 -Back '#F1F5F9' -Fore '#475569' -Size 10.0
  $btnClose.Add_Click({ try { $script:Ui.Form.Close() } catch { } })
  $footer.Controls.Add($btnClose)
  $ui.BtnClose = $btnClose

  # ---------- 설치 비밀번호 게이트 화면 (마법사가 열리면 가장 먼저 표시) ----------
  #  헤더(0~96) 아래 전체를 덮는 패널이라, 검증을 통과해야만 아래의 5단계 설치 화면이 보입니다.
  $gate = New-Object System.Windows.Forms.Panel
  $gate.Location = New-Object System.Drawing.Point(0, 96)
  $gate.Size = New-Object System.Drawing.Size(820, 544)
  $gate.BackColor = Get-UiColor '#F1F5F9'
  $form.Controls.Add($gate)
  $ui.PasscodePanel = $gate

  $gateCard = New-Object System.Windows.Forms.Panel
  $gateCard.Location = New-Object System.Drawing.Point(60, 62)
  $gateCard.Size = New-Object System.Drawing.Size(700, 400)
  $gateCard.BackColor = [System.Drawing.Color]::White
  $gateCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
  $gate.Controls.Add($gateCard)

  $gateAccent = New-Object System.Windows.Forms.Panel
  $gateAccent.Location = New-Object System.Drawing.Point(0, 0)
  $gateAccent.Size = New-Object System.Drawing.Size(698, 4)
  $gateAccent.BackColor = Get-UiColor '#2563EB'
  $gateCard.Controls.Add($gateAccent)

  $lblGateKey = New-Object System.Windows.Forms.Label
  $lblGateKey.Text = 'SECURE INSTALL'
  $lblGateKey.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $lblGateKey.ForeColor = Get-UiColor '#2563EB'
  $lblGateKey.BackColor = [System.Drawing.Color]::White
  $lblGateKey.AutoSize = $true
  $lblGateKey.Location = New-Object System.Drawing.Point(42, 30)
  $gateCard.Controls.Add($lblGateKey)

  $lblGateTitle = New-Object System.Windows.Forms.Label
  $lblGateTitle.Text = '설치 비밀번호(코드)를 입력해 주세요.'
  $lblGateTitle.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]15.0, [System.Drawing.FontStyle]::Bold)
  $lblGateTitle.ForeColor = Get-UiColor '#0F172A'
  $lblGateTitle.BackColor = [System.Drawing.Color]::White
  $lblGateTitle.AutoSize = $true
  $lblGateTitle.Location = New-Object System.Drawing.Point(40, 54)
  $gateCard.Controls.Add($lblGateTitle)

  $lblGateSub = New-Object System.Windows.Forms.Label
  $lblGateSub.Text = '안내받은 설치 비밀번호를 입력하면 5단계 자동 설치가 바로 시작됩니다.'
  $lblGateSub.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.5)
  $lblGateSub.ForeColor = Get-UiColor '#64748B'
  $lblGateSub.BackColor = [System.Drawing.Color]::White
  $lblGateSub.AutoSize = $true
  $lblGateSub.Location = New-Object System.Drawing.Point(42, 98)
  $gateCard.Controls.Add($lblGateSub)

  $lblGateBox = New-Object System.Windows.Forms.Label
  $lblGateBox.Text = '설치 비밀번호'
  $lblGateBox.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5, [System.Drawing.FontStyle]::Bold)
  $lblGateBox.ForeColor = Get-UiColor '#64748B'
  $lblGateBox.BackColor = [System.Drawing.Color]::White
  $lblGateBox.AutoSize = $true
  $lblGateBox.Location = New-Object System.Drawing.Point(42, 138)
  $gateCard.Controls.Add($lblGateBox)

  $passBox = New-Object System.Windows.Forms.TextBox
  $passBox.UseSystemPasswordChar = $true
  $passBox.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]15.0)
  $passBox.BackColor = Get-UiColor '#F8FAFC'
  $passBox.ForeColor = Get-UiColor '#0F172A'
  $passBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
  $passBox.Location = New-Object System.Drawing.Point(42, 160)
  $passBox.Size = New-Object System.Drawing.Size(614, 38)
  $passBox.MaxLength = 128
  $passBox.Add_KeyDown({
    param($s, $e)
    try {
      if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
        $e.SuppressKeyPress = $true
        $script:Ui.PasscodeOk.PerformClick()
      }
    } catch { }
  })
  $gateCard.Controls.Add($passBox)
  $ui.PasscodeBox = $passBox

  $passErr = New-Object System.Windows.Forms.Label
  $passErr.Text = ''
  $passErr.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.5, [System.Drawing.FontStyle]::Bold)
  $passErr.ForeColor = Get-UiColor '#DC2626'
  $passErr.BackColor = [System.Drawing.Color]::White
  $passErr.Size = New-Object System.Drawing.Size(614, 24)
  $passErr.Location = New-Object System.Drawing.Point(42, 206)
  $gateCard.Controls.Add($passErr)
  $ui.PasscodeError = $passErr

  $btnPassOk = New-UiButton -Text '확인하고 설치 시작' -X 42 -Y 240 -W 614 -H 54 -Back '#2563EB' -Fore '#FFFFFF' -Size 12.0
  $btnPassOk.Add_Click({
    try {
      $g = $script:Ui
      $code = [string]$g.PasscodeBox.Text
      $g.PasscodeOk.Enabled = $false
      $g.PasscodeOk.Text = '비밀번호 확인 중...'
      $g.PasscodeError.Text = ''
      Pump-Ui

      $expected = ''
      $netError = ''
      try { $expected = Get-PasscodeHash } catch { $netError = [string]$_.Exception.Message }

      $g.PasscodeOk.Text = '확인하고 설치 시작'
      $g.PasscodeOk.Enabled = $true

      if ($netError -or [string]::IsNullOrEmpty($expected)) {
        $g.PasscodeError.Text = '비밀번호 확인 서버에 연결할 수 없습니다. 인터넷 연결을 확인한 뒤 다시 시도해 주세요.'
        try { $g.PasscodeBox.Focus() } catch { }
        Pump-Ui
        return
      }
      if (Test-Passcode -Code $code -ExpectedHash $expected) {
        # 검증 성공 → 즉시 5단계 설치 화면으로 전환
        $script:PasscodeOk = $true
        $g.PasscodeError.Text = ''
        try { $g.PasscodePanel.Visible = $false } catch { }
        Set-StatusUi '설치를 준비하고 있습니다...' '#334155'
        Set-ProgressUi 0
        Pump-Ui
      } else {
        $g.PasscodeError.Text = '설치 비밀번호가 올바르지 않습니다. 다시 확인해 주세요.'
        $g.PasscodeBox.Text = ''
        try { $g.PasscodeBox.Focus() } catch { }
        Pump-Ui
      }
    } catch { }
  })
  $gateCard.Controls.Add($btnPassOk)
  $ui.PasscodeOk = $btnPassOk

  $btnPassClose = New-UiButton -Text '닫기' -X 556 -Y 314 -W 100 -H 40 -Back '#E2E8F0' -Fore '#475569' -Size 10.0
  $btnPassClose.Add_Click({ try { $script:Ui.Form.Close() } catch { } })
  $gateCard.Controls.Add($btnPassClose)
  $ui.PasscodeClose = $btnPassClose

  # 게이트 패널을 맨 앞으로 올려 설치 화면(진행률·5단계·로그·하단 버튼)을 덮습니다.
  $gate.BringToFront()
  $form.Add_Shown({ try { $script:Ui.PasscodeBox.Focus() } catch { } })

  $ui.ActionMode = 'busy'
  $ui.Recheck = $false
  $ui.TailscalePath = ''
  $ui.InfoText = ''
  $ui.CopyResetTimer = $null

  # 이모지가 들어간 버튼은 Segoe UI Emoji 글꼴로 지정합니다 (한글은 자동 대체 표시).
  Set-ButtonEmoji $ui.BtnPrimary '10.5'
  Set-ButtonEmoji $ui.BtnSecondary '10'
  Set-ButtonEmoji $ui.CopyButton '15'

  $script:Ui = $ui
  return $form
}

# ============================================================================
#  아래는 이 스크립트가 생성하는 파일들의 원본 템플릿입니다.
#  (직접 수정할 필요 없습니다. 설치할 때 C:\pickle-bridge\ 에 그대로 저장됩니다.)
#  ※ pc-bridge 템플릿 안의 @@HERE_STRING_END@@ 줄은 설치 시 원래의 '@ 로 되돌려집니다.
# ============================================================================
$PcBridgeTemplate = @'
param([int]$Port = 8787)
# Pickle PC bridge v2.1 · security hardened (kit v1.0.6)
#  - multi-threaded accept + runspace pool (32) so /ping and /lock never block
#  - /exec is serialized by default via SemaphoreSlim(1,1) so concurrent callers
#    (e.g. several AIs sharing this PC) queue cleanly instead of colliding on UI/Edge/KakaoTalk
#  - optional body fields: "owner":"my-ai", "nolock":true, "waitSec":60
#  - every response carries Access-Control-Allow-Origin: * and the matching preflight
#    headers; OPTIONS is answered 204 No Content WITHOUT authentication so a browser
#    page (monitor.html on GitHub Pages) can call GET /ping and GET /lock directly
#  - security: constant-time secret checks, per-IP auth-failure lockout (5 fails -> 10 min,
#    HTTP 429 + Retry-After), gentle per-IP rate limit, secret-safe logging, minimal error
#    bodies, security headers (nosniff / no-store / no-referrer)
#  - optional license gate: when C:\pickle-bridge\license.json has license_url + license_key,
#    the key is verified against the private license backend and cached with a grace period.
#    No license.json = owner/local mode = no gate (default).
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"

try {
  if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  }
} catch { }

# PowerShell 7(.NET Core+): tiny C# shim so Test-SecureEqual can call CryptographicOperations.FixedTimeEquals.
# Windows PowerShell 5.1 (.NET Framework 4.x) has no such API and uses the non-short-circuit XOR loop instead.
try {
  if (($PSVersionTable.PSVersion.Major -ge 6) -and (-not ('PickleBridgeSecure' -as [type]))) {
    Add-Type -TypeDefinition 'public static class PickleBridgeSecure { public static bool FixedEq(byte[] a, byte[] b) { if (a == null || b == null) return false; if (a.Length != b.Length) return false; return System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(a, b); } }' -ErrorAction Stop
  }
} catch { }

$Root       = "C:\pickle-bridge"
$LogFile    = Join-Path $Root "bridge.log"
$Token      = (Get-Content (Join-Path $Root "token.txt") -Raw).Trim()
$DefTimeout = 180
$MaxTimeout = 900
$PoolSize   = 32
$BridgeVersion = "2.1"
$ExecLock   = New-Object System.Threading.SemaphoreSlim(1, 1)
$LockState  = [hashtable]::Synchronized(@{ busy = $false; owner = ""; since = ""; cmd = "" })

# ---- security / license shared state (thread-safe across the runspace pool) ---
$SecLock  = New-Object System.Threading.SemaphoreSlim(1, 1)
$SecState = [hashtable]::Synchronized(@{ ips = @{}; reqs = 0 })
$LicState = [hashtable]::Synchronized(@{
  checking = $false
  status = ""
  plan = ""
  expiresAt = ""
  lastOkTicks = [long]0
  lastAttemptTicks = [long]0
  nextCheckTicks = [long]0
  anchorTicks = [long][DateTime]::UtcNow.Ticks
})

# optional render key (only used by /render-* routes when present; never logged)
$RenderKey = ""
try {
  $rkPath = Join-Path $Root "render-key.txt"
  if (Test-Path $rkPath) { $RenderKey = ([string](Get-Content $rkPath -Raw)).Trim() }
} catch { }

# optional license config: license.json { "license_url": "https://...", "license_key": "...", "grace_hours": 48, "check_interval_minutes": 60 }
# Missing / empty license_url  -> owner/local mode (no gate).
$LicenseCfg = @{ Enabled = $false; Valid = $false; Url = ""; Key = ""; KeyId = ""; IntervalSec = 21600; GraceSec = 172800 }
$LicensePaths = @{ Cache = (Join-Path $Root "license-cache.json"); DeviceId = "" }
try {
  $licFile = Join-Path $Root "license.json"
  if (Test-Path $licFile) {
    $lj = $null
    try { $lj = ([System.IO.File]::ReadAllText($licFile, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json } catch { $lj = $null }
    if ($null -ne $lj) {
      $lUrl = ""
      $lKey = ""
      try {
        if ($lj.PSObject.Properties["license_url"]) { $lUrl = ([string]$lj.license_url).Trim() }
        if ($lj.PSObject.Properties["license_key"]) { $lKey = ([string]$lj.license_key).Trim() }
      } catch { }
      if ($lUrl) {
        $intervalMin = 60
        $graceHours = 48
        try {
          if ($lj.PSObject.Properties["check_interval_minutes"]) { $v = [int]$lj.check_interval_minutes; if ($v -ge 5) { $intervalMin = [Math]::Min($v, 1440) } }
        } catch { }
        try {
          if ($lj.PSObject.Properties["grace_hours"]) { $v = [int]$lj.grace_hours; if ($v -ge 1) { $graceHours = [Math]::Min($v, 168) } }
        } catch { }
        $keyId = ""
        try {
          $sha = [System.Security.Cryptography.SHA256]::Create()
          try { $hb = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($lKey)) } finally { try { $sha.Dispose() } catch { } }
          $keyId = (([System.BitConverter]::ToString($hb) -replace "-", "").ToLowerInvariant())
          if ($keyId.Length -gt 12) { $keyId = $keyId.Substring(0, 12) }
        } catch { $keyId = "" }
        $valid = ($lUrl -match "^https://") -and ($lKey.Length -ge 8)
        $LicenseCfg = @{ Enabled = $true; Valid = $valid; Url = $lUrl; Key = $lKey; KeyId = $keyId; IntervalSec = ($intervalMin * 60); GraceSec = ($graceHours * 3600) }
        # stable anonymous device id for max_devices checks (random, not hardware fingerprint)
        $devFile = Join-Path $Root "device-id.txt"
        $dev = ""
        try { if (Test-Path $devFile) { $dev = ([string](Get-Content $devFile -Raw)).Trim() } } catch { }
        if ($dev.Length -lt 8) {
          try {
            $b = New-Object byte[] 16
            $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
            try { $rng.GetBytes($b) } finally { try { $rng.Dispose() } catch { } }
            $dev = -join ($b | ForEach-Object { $_.ToString("x2") })
            [System.IO.File]::WriteAllText($devFile, $dev, (New-Object System.Text.UTF8Encoding($false)))
          } catch { }
        }
        $LicensePaths.DeviceId = $dev
        # load advisory cache only when it belongs to this license key
        try {
          if (Test-Path $LicensePaths.Cache) {
            $cj = ([System.IO.File]::ReadAllText($LicensePaths.Cache, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json
            if ($null -ne $cj -and $cj.PSObject.Properties["key_id"] -and ([string]$cj.key_id) -eq $keyId) {
              if ($cj.PSObject.Properties["status"]) { $LicState.status = ([string]$cj.status).ToLowerInvariant().Trim() }
              if ($cj.PSObject.Properties["plan"]) { $LicState.plan = [string]$cj.plan }
              if ($cj.PSObject.Properties["expires_at"]) { $LicState.expiresAt = [string]$cj.expires_at }
              if ($cj.PSObject.Properties["last_verified_at"]) {
                try { $LicState.lastOkTicks = [long]([DateTimeOffset]::Parse(([string]$cj.last_verified_at)).UtcDateTime.Ticks) } catch { }
              }
            }
          }
        } catch { }
      }
    }
  }
} catch { }

function Write-Log([string]$m) {
  try { Add-Content -Path $LogFile -Value ((Get-Date -Format "yyyy-MM-dd HH:mm:ss") + "  [server] " + $m) -Encoding UTF8 } catch { }
}

$handler = @'
param($ctx, $Token, $DefTimeout, $MaxTimeout, $LogFile, $ExecLock, $LockState, $BridgeVersion, $RenderKey, $LicenseCfg, $LicState, $SecState, $SecLock, $LicensePaths)

$TicksPerSec       = [long]10000000
$AuthFailWindowSec = 300
$AuthFailMax       = 5
$LockoutSec        = 600
$RateGeneralPerMin = 60
$RateUnauthPerMin  = 30
$RateWindowSec     = 60

function Add-Cors($res) {
  try {
    $res.Headers["Access-Control-Allow-Origin"] = "*"
    $res.Headers["Access-Control-Allow-Headers"] = "Authorization, Content-Type, X-Render-Key"
    $res.Headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
    $res.Headers["Access-Control-Max-Age"] = "600"
    $res.Headers["Access-Control-Expose-Headers"] = "Retry-After"
  } catch { }
}

function Add-SecurityHeaders($res) {
  try {
    $res.Headers["X-Content-Type-Options"] = "nosniff"
    $res.Headers["Cache-Control"] = "no-store"
    $res.Headers["Referrer-Policy"] = "no-referrer"
  } catch { }
}

function Send-Json($res, [int]$code, $obj, $extraHeaders = $null) {
  try {
    Add-Cors $res
    Add-SecurityHeaders $res
    if ($null -ne $extraHeaders) {
      foreach ($hk in @($extraHeaders.Keys)) {
        try { $res.Headers[[string]$hk] = [string]$extraHeaders[$hk] } catch { }
      }
    }
    $json = $obj | ConvertTo-Json -Depth 6 -Compress
    $buf = [System.Text.Encoding]::UTF8.GetBytes($json)
    $res.StatusCode = $code
    $res.ContentType = "application/json; charset=utf-8"
    $res.ContentLength64 = $buf.Length
    $res.OutputStream.Write($buf, 0, $buf.Length)
  } catch { } finally { try { $res.OutputStream.Close() } catch { } }
}

function Get-Sha256Bytes([string]$Text) {
  if ($null -eq $Text) { $Text = "" }
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try { return [byte[]]$sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) }
  finally { try { $sha.Dispose() } catch { } }
}

function Test-SecureEqual([string]$A, [string]$B) {
  # Constant-time secret compare: SHA-256 both sides to a fixed 32 bytes, then compare
  # without short-circuiting. Uses CryptographicOperations.FixedTimeEquals on PowerShell 7
  # (PickleBridgeSecure shim compiled at startup); falls back to an XOR loop on PS 5.1.
  $da = Get-Sha256Bytes ([string]$A)
  $db = Get-Sha256Bytes ([string]$B)
  try {
    $t = "PickleBridgeSecure" -as [type]
    if ($null -ne $t -and $da.Length -eq $db.Length) { return [bool]$t::FixedEq($da, $db) }
  } catch { }
  $diff = 0
  for ($i = 0; $i -lt $da.Length; $i++) {
    $yb = 0
    if ($i -lt $db.Length) { $yb = $db[$i] }
    $diff = $diff -bor ($da[$i] -bxor $yb)
  }
  if ($da.Length -ne $db.Length) { return $false }
  return ($diff -eq 0)
}

function Mask-Secrets([string]$text) {
  if ($null -eq $text) { return "" }
  $t = [string]$text
  try {
    if (-not [string]::IsNullOrEmpty($Token)) { $t = $t.Replace([string]$Token, "***") }
    if (-not [string]::IsNullOrEmpty([string]$RenderKey)) { $t = $t.Replace([string]$RenderKey, "***") }
    if ($null -ne $LicenseCfg -and [bool]$LicenseCfg.Enabled -and -not [string]::IsNullOrEmpty([string]$LicenseCfg.Key)) { $t = $t.Replace([string]$LicenseCfg.Key, "***") }
  } catch { }
  try { $t = [regex]::Replace($t, "(?i)(Bearer\s+)[A-Za-z0-9\-\._~\+/]+=*", '$1***') } catch { }
  try { $t = [regex]::Replace($t, "(?i)(X-Render-Key\s*[:=]\s*)\S+", '$1***') } catch { }
  try { $t = [regex]::Replace($t, "(?i)(""?[A-Za-z_]*(?:license_key|token|render_key|passcode|password)""?\s*[:=]\s*""?)[^""\s,}]+", '$1***') } catch { }
  return $t
}

function Get-ClientIp($req) {
  $remote = ""
  try { $remote = [string]$req.RemoteEndPoint.Address } catch { $remote = "" }
  $isLocal = $false
  try {
    $ip = $null
    if ([System.Net.IPAddress]::TryParse($remote, [ref]$ip)) {
      if ($ip.IsIPv4MappedToIPv6) { $ip = $ip.MapToIPv4() }
      if ([System.Net.IPAddress]::IsLoopback($ip)) { $isLocal = $true }
      $bytes = $ip.GetAddressBytes()
      # Tailscale CGNAT 100.64.0.0/10 and IPv6 fd7a:115c:a1e0::/48
      if ($bytes.Length -eq 4 -and $bytes[0] -eq 100 -and $bytes[1] -ge 64 -and $bytes[1] -le 127) { $isLocal = $true }
      if ($bytes.Length -eq 16 -and $bytes[0] -eq 253 -and $bytes[1] -eq 122 -and $bytes[2] -eq 17 -and $bytes[3] -eq 92) { $isLocal = $true }
      $remote = $ip.ToString()
    }
  } catch { }
  if ($isLocal) {
    $xff = ""
    try { $xff = [string]$req.Headers["X-Forwarded-For"] } catch { $xff = "" }
    if (-not [string]::IsNullOrWhiteSpace($xff)) {
      $first = ""
      try { $xffParts = $xff -split ","; $first = ([string]$xffParts[0]).Trim() } catch { $first = "" }
      $parsed = $null
      if ([System.Net.IPAddress]::TryParse($first, [ref]$parsed)) {
        if ($parsed.IsIPv4MappedToIPv6) { $parsed = $parsed.MapToIPv4() }
        return $parsed.ToString()
      }
    }
  }
  if ([string]::IsNullOrEmpty($remote)) { return "unknown" }
  return $remote
}

function Get-IpEntry($state, [string]$ip) {
  # caller must hold $SecLock
  $ips = $state.ips
  if ($null -eq $ips) { $ips = @{}; $state.ips = $ips }
  $e = $ips[$ip]
  if ($null -eq $e) {
    $e = @{
      fails = 0
      failFirst = [long]0
      lockedUntil = [long]0
      gen = (New-Object System.Collections.ArrayList)
      unauth = (New-Object System.Collections.ArrayList)
      lastSeen = [long]0
    }
    $ips[$ip] = $e
  }
  return $e
}

function Remove-OldListItems($list, [long]$cutoffTicks) {
  if ($null -eq $list) { return }
  $remove = 0
  $count = $list.Count
  while ($remove -lt $count -and [long]$list[$remove] -le $cutoffTicks) { $remove++ }
  for ($k = 0; $k -lt $remove; $k++) { try { $list.RemoveAt(0) } catch { } }
}

function Invoke-LicenseVerify($cfg, $paths, [string]$bridgeVer) {
  $out = @{ Ok = $false; Status = ""; Plan = ""; ExpiresAt = ""; Error = "" }
  try {
    $payload = @{
      action = "verify"
      license_key = [string]$cfg.Key
      device_id = [string]$paths.DeviceId
      device_name = [string]$env:COMPUTERNAME
      bridge_version = [string]$bridgeVer
    } | ConvertTo-Json -Depth 4 -Compress
    $headers = @{ "Cache-Control" = "no-cache"; "Pragma" = "no-cache" }
    $resp = Invoke-RestMethod -Uri ([string]$cfg.Url) -Method Post -ContentType "application/json; charset=utf-8" -Headers $headers -Body $payload -TimeoutSec 6 -UseBasicParsing -ErrorAction Stop
    $st = ""
    if ($null -ne $resp) {
      try { if ($resp.PSObject.Properties["status"]) { $st = ([string]$resp.status).ToLowerInvariant().Trim() } } catch { $st = "" }
    }
    if ($st -eq "active" -or $st -eq "expired" -or $st -eq "suspended") {
      $out.Ok = $true
      $out.Status = $st
      try { if ($resp.PSObject.Properties["plan"]) { $out.Plan = [string]$resp.plan } } catch { }
      try { if ($resp.PSObject.Properties["expires_at"]) { $out.ExpiresAt = [string]$resp.expires_at } } catch { }
    } else {
      $out.Error = "invalid_response"
    }
  } catch {
    $out.Error = [string]$_.Exception.Message
  }
  return $out
}

function Save-LicenseCache($cfg, $paths, [string]$status, [string]$plan, [string]$expiresAt, [long]$verifiedTicks) {
  $dst = [string]$paths.Cache
  if ([string]::IsNullOrEmpty($dst)) { return }
  try {
    $obj = @{
      key_id = [string]$cfg.KeyId
      status = $status
      plan = $plan
      expires_at = $expiresAt
      last_verified_at = ([DateTime]::new($verifiedTicks, [System.DateTimeKind]::Utc)).ToString("yyyy-MM-ddTHH:mm:ssZ")
    }
    $json = $obj | ConvertTo-Json -Depth 4
    $tmp = $dst + ".tmp-" + [Guid]::NewGuid().ToString("N").Substring(0, 8)
    [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
    try {
      if (Test-Path $dst) {
        try { [System.IO.File]::Replace($tmp, $dst, $null) } catch { [System.IO.File]::Copy($tmp, $dst, $true); try { [System.IO.File]::Delete($tmp) } catch { } }
      } else {
        [System.IO.File]::Move($tmp, $dst)
      }
    } catch { try { [System.IO.File]::Delete($tmp) } catch { } }
  } catch { }
}

function Log-Exec([string]$m) {
  try { Add-Content -Path $LogFile -Value ((Get-Date -Format "yyyy-MM-dd HH:mm:ss") + "  [exec] " + (Mask-Secrets ([string]$m))) -Encoding UTF8 } catch { }
}

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$req = $ctx.Request
$res = $ctx.Response
try {
  $path = $req.Url.AbsolutePath

  # CORS preflight: answered immediately, without authentication, for every path
  if ($req.HttpMethod -eq "OPTIONS") {
    try {
      Add-Cors $res
      Add-SecurityHeaders $res
      $res.StatusCode = 204
      $res.OutputStream.Close()
    } catch { }
    return
  }

  $clientIp = Get-ClientIp $req
  $nowTicks = [DateTime]::UtcNow.Ticks

  # ---- 1) per-IP lockout + gentle per-IP rate limit ---------------------------
  $gate = $null
  [void]$SecLock.Wait()
  try {
    $entry = Get-IpEntry $SecState $clientIp
    $entry.lastSeen = $nowTicks
    if ([long]$entry.lockedUntil -gt 0 -and $nowTicks -ge [long]$entry.lockedUntil) {
      $entry.lockedUntil = [long]0
      $entry.fails = 0
      $entry.failFirst = [long]0
    }
    if ([long]$entry.lockedUntil -gt $nowTicks) {
      $retry = [int][Math]::Ceiling(([long]$entry.lockedUntil - $nowTicks) / 10000000.0)
      if ($retry -lt 1) { $retry = 1 }
      $gate = @{ Action = "locked"; RetryAfter = $retry }
    } else {
      Remove-OldListItems $entry.gen ($nowTicks - ($RateWindowSec * $TicksPerSec))
      if ($entry.gen.Count -ge $RateGeneralPerMin) {
        $oldest = [long]$entry.gen[0]
        $retry = [int][Math]::Ceiling((($oldest + ($RateWindowSec * $TicksPerSec)) - $nowTicks) / 10000000.0)
        if ($retry -lt 1) { $retry = 1 }
        $gate = @{ Action = "rate"; RetryAfter = $retry }
      } else {
        [void]$entry.gen.Add($nowTicks)
        $gate = @{ Action = "ok" }
      }
    }
    $SecState.reqs = [int]$SecState.reqs + 1
    if (($SecState.reqs % 200) -eq 0 -and $SecState.ips.Count -gt 64) {
      $staleKeys = @()
      $staleAge = ($LockoutSec + $RateWindowSec) * $TicksPerSec
      foreach ($k in @($SecState.ips.Keys)) {
        $x = $SecState.ips[$k]
        if ($null -ne $x -and ($nowTicks - [long]$x.lastSeen) -gt $staleAge) { $staleKeys += $k }
      }
      foreach ($k in $staleKeys) { try { [void]$SecState.ips.Remove($k) } catch { } }
    }
  } finally { try { [void]$SecLock.Release() } catch { } }

  if ($gate.Action -eq "locked") {
    Send-Json $res 429 @{ok=$false;error="too_many_attempts"} @{ "Retry-After" = [string]$gate.RetryAfter }
    return
  }
  if ($gate.Action -eq "rate") {
    Send-Json $res 429 @{ok=$false;error="rate_limited"} @{ "Retry-After" = [string]$gate.RetryAfter }
    return
  }

  # ---- 2) authentication (constant-time secret comparison) --------------------
  $authHeader = ""
  try { $authHeader = [string]$req.Headers["Authorization"] } catch { $authHeader = "" }
  $bearer = ""
  try {
    $am = [regex]::Match($authHeader, '^\s*Bearer\s+(\S+)\s*$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($am.Success) { $bearer = $am.Groups[1].Value }
  } catch { }
  $renderHdr = ""
  try { $renderHdr = [string]$req.Headers["X-Render-Key"] } catch { $renderHdr = "" }
  $isRenderPath = ($path -like "/render-*")
  $authed = $false
  if (-not [string]::IsNullOrEmpty($Token) -and -not [string]::IsNullOrEmpty($bearer)) {
    if (Test-SecureEqual $bearer $Token) { $authed = $true }
  }
  if (-not $authed -and $isRenderPath -and -not [string]::IsNullOrEmpty([string]$RenderKey) -and -not [string]::IsNullOrEmpty($renderHdr)) {
    if (Test-SecureEqual $renderHdr ([string]$RenderKey)) { $authed = $true }
  }

  if (-not $authed) {
    $deny = $null
    [void]$SecLock.Wait()
    try {
      $entry = Get-IpEntry $SecState $clientIp
      Remove-OldListItems $entry.unauth ($nowTicks - ($RateWindowSec * $TicksPerSec))
      [void]$entry.unauth.Add($nowTicks)
      if (($nowTicks - [long]$entry.failFirst) -gt ($AuthFailWindowSec * $TicksPerSec)) {
        $entry.fails = 0
        $entry.failFirst = $nowTicks
      }
      if ([int]$entry.fails -le 0) { $entry.failFirst = $nowTicks }
      $entry.fails = [int]$entry.fails + 1
      if ([int]$entry.fails -ge $AuthFailMax) {
        $entry.lockedUntil = $nowTicks + ($LockoutSec * $TicksPerSec)
        $deny = @{ Kind = "locked"; RetryAfter = $LockoutSec }
      } elseif ($entry.unauth.Count -ge $RateUnauthPerMin) {
        $oldest = [long]$entry.unauth[0]
        $retry = [int][Math]::Ceiling((($oldest + ($RateWindowSec * $TicksPerSec)) - $nowTicks) / 10000000.0)
        if ($retry -lt 1) { $retry = 1 }
        $deny = @{ Kind = "rate"; RetryAfter = $retry }
      } else {
        $deny = @{ Kind = "deny" }
      }
    } finally { try { [void]$SecLock.Release() } catch { } }
    if ($deny.Kind -eq "locked") {
      Send-Json $res 429 @{ok=$false;error="too_many_attempts"} @{ "Retry-After" = [string]$deny.RetryAfter }
      return
    }
    if ($deny.Kind -eq "rate") {
      Send-Json $res 429 @{ok=$false;error="rate_limited"} @{ "Retry-After" = [string]$deny.RetryAfter }
      return
    }
    Send-Json $res 401 @{ok=$false;error="unauthorized"}
    return
  }

  # successful auth clears this IP's consecutive failure counter
  [void]$SecLock.Wait()
  try {
    $entry = Get-IpEntry $SecState $clientIp
    if ([int]$entry.fails -ne 0 -or [long]$entry.failFirst -ne 0) {
      $entry.fails = 0
      $entry.failFirst = [long]0
    }
    if ($entry.unauth.Count -gt 0) { $entry.unauth.Clear() }
  } finally { try { [void]$SecLock.Release() } catch { } }

  # ---- 3) optional license gate (no license.json = owner/local mode) -----------
  $licAllowed = $true
  $licError = ""
  $licStatus = "local"
  $licPlan = ""
  $licExpires = ""
  if ($null -ne $LicenseCfg -and [bool]$LicenseCfg.Enabled) {
    if (-not [bool]$LicenseCfg.Valid) {
      $licAllowed = $false
      $licError = "license_invalid_config"
      $licStatus = "unverified"
    } else {
      $needCheck = $false
      [void]$SecLock.Wait()
      try {
        if (-not [bool]$LicState.checking) {
          if ($nowTicks -ge [long]$LicState.nextCheckTicks) {
            $LicState.checking = $true
            $needCheck = $true
          }
        }
      } finally { try { [void]$SecLock.Release() } catch { } }

      if ($needCheck) {
        $vr = $null
        try { $vr = Invoke-LicenseVerify $LicenseCfg $LicensePaths $BridgeVersion } catch { $vr = @{ Ok = $false; Status = ""; Plan = ""; ExpiresAt = ""; Error = "exception" } }
        $afterTicks = [DateTime]::UtcNow.Ticks
        [void]$SecLock.Wait()
        try {
          $LicState.lastAttemptTicks = $afterTicks
          $LicState.checking = $false
          if ([bool]$vr.Ok) {
            $LicState.status = [string]$vr.Status
            $LicState.plan = [string]$vr.Plan
            $LicState.expiresAt = [string]$vr.ExpiresAt
            $LicState.lastOkTicks = $afterTicks
            $LicState.nextCheckTicks = $afterTicks + ([long]$LicenseCfg.IntervalSec * $TicksPerSec)
          } else {
            $LicState.nextCheckTicks = $afterTicks + (300 * $TicksPerSec)
          }
        } finally { try { [void]$SecLock.Release() } catch { } }
        if ([bool]$vr.Ok) {
          Save-LicenseCache $LicenseCfg $LicensePaths ([string]$vr.Status) ([string]$vr.Plan) ([string]$vr.ExpiresAt) $afterTicks
          Log-Exec ("license: verified status=" + [string]$vr.Status + " plan=" + [string]$vr.Plan + " expires=" + [string]$vr.ExpiresAt)
        } else {
          Log-Exec ("license: verify failed (" + (Mask-Secrets ([string]$vr.Error)) + ")")
        }
      }

      $ls = @{ status = ""; plan = ""; expiresAt = ""; lastOkTicks = [long]0; anchorTicks = [long]0 }
      [void]$SecLock.Wait()
      try {
        $ls.status = [string]$LicState.status
        $ls.plan = [string]$LicState.plan
        $ls.expiresAt = [string]$LicState.expiresAt
        $ls.lastOkTicks = [long]$LicState.lastOkTicks
        $ls.anchorTicks = [long]$LicState.anchorTicks
      } finally { try { [void]$SecLock.Release() } catch { } }
      $licPlan = $ls.plan
      $licExpires = $ls.expiresAt
      $graceTicks = [long]$LicenseCfg.GraceSec * $TicksPerSec
      $baseTicks = [long]$ls.lastOkTicks
      if ($baseTicks -le 0) { $baseTicks = [long]$ls.anchorTicks }
      $age = $nowTicks - $baseTicks
      $withinGrace = ($age -le $graceTicks -and $age -ge (-300 * $TicksPerSec))
      if ($ls.status -eq "suspended") {
        $licAllowed = $false
        $licError = "license_suspended"
        $licStatus = "suspended"
      } elseif ($ls.status -eq "expired") {
        $licAllowed = $false
        $licError = "license_expired"
        $licStatus = "expired"
      } elseif ($ls.status -eq "active") {
        if ($withinGrace) { $licAllowed = $true; $licStatus = "active" }
        else { $licAllowed = $false; $licError = "license_unverified"; $licStatus = "unverified" }
      } else {
        if ($withinGrace) { $licAllowed = $true; $licStatus = "unverified" }
        else { $licAllowed = $false; $licError = "license_unverified"; $licStatus = "unverified" }
      }
    }
  }

  # ---- 4) routes --------------------------------------------------------------
  if ($req.HttpMethod -eq "GET" -and $path -eq "/ping") {
    $ping = @{
      ok = $true
      version = $BridgeVersion
      host = $env:COMPUTERNAME
      user = $env:USERNAME
      os = [System.Environment]::OSVersion.VersionString
      time = (Get-Date).ToString("s")
      busy = $LockState.busy
      owner = $LockState.owner
      license_status = $licStatus
    }
    if ($null -ne $LicenseCfg -and [bool]$LicenseCfg.Enabled) {
      $ping.license_ok = [bool]$licAllowed
      if ($licPlan) { $ping.license_plan = $licPlan }
      if ($licExpires) { $ping.license_expires_at = $licExpires }
    }
    Send-Json $res 200 $ping
    return
  }

  if (-not $licAllowed) {
    Send-Json $res 403 @{ok=$false;error=$licError}
    return
  }

  if ($req.HttpMethod -eq "GET" -and $path -eq "/lock") {
    Send-Json $res 200 @{ok=$true;busy=$LockState.busy;owner=$LockState.owner;since=$LockState.since;cmd=$LockState.cmd}
    return
  }

  if ($req.HttpMethod -eq "POST" -and $path -eq "/exec") {
    $sr = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
    $raw = $sr.ReadToEnd(); $sr.Close()
    $body = $null
    try { $body = $raw | ConvertFrom-Json } catch { Send-Json $res 400 @{ok=$false;error="invalid json"}; return }
    $cmd = [string]$body.cmd
    if ([string]::IsNullOrWhiteSpace($cmd)) { Send-Json $res 400 @{ok=$false;error="empty cmd"}; return }

    $tmo = $DefTimeout
    if ($body.PSObject.Properties["timeout"]) {
      try { $v = [int]$body.timeout; if ($v -ge 5) { $tmo = [Math]::Min($v, $MaxTimeout) } } catch { }
    }
    $owner = "unknown"
    if ($body.PSObject.Properties["owner"] -and -not [string]::IsNullOrWhiteSpace([string]$body.owner)) {
      $owner = [string]$body.owner
    }
    $nolock = $false
    if ($body.PSObject.Properties["nolock"]) {
      try { $nolock = [bool]$body.nolock } catch { }
    }
    $waitSec = $tmo
    if ($body.PSObject.Properties["waitSec"]) {
      try { $wv = [int]$body.waitSec; if ($wv -ge 0) { $waitSec = [Math]::Min($wv, $MaxTimeout) } } catch { }
    }

    $acquired = $false
    if (-not $nolock) {
      $acquired = $ExecLock.Wait($waitSec * 1000)
      if (-not $acquired) {
        Log-Exec ("BUSY owner=" + $owner + " heldBy=" + $LockState.owner + " since=" + $LockState.since)
        Send-Json $res 503 @{ok=$false;busy=$true;heldBy=$LockState.owner;since=$LockState.since;error="bridge busy (another task is running)"}
        return
      }
    }

    try {
      if ($acquired) {
        $LockState.busy  = $true
        $LockState.owner = $owner
        $LockState.since = (Get-Date).ToString("s")
        $LockState.cmd   = Mask-Secrets ($cmd.Substring(0, [Math]::Min(80, $cmd.Length)))
      }

      $psi = New-Object System.Diagnostics.ProcessStartInfo
      $psi.FileName = "powershell.exe"
      $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes("[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; " + $cmd))
      $psi.RedirectStandardOutput = $true
      $psi.RedirectStandardError = $true
      $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
      $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
      $psi.UseShellExecute = $false
      $psi.CreateNoWindow = $true

      $proc = [System.Diagnostics.Process]::Start($psi)
      $outTask = $proc.StandardOutput.ReadToEndAsync()
      $errTask = $proc.StandardError.ReadToEndAsync()
      $exited = $proc.WaitForExit($tmo * 1000)

      if (-not $exited) {
        try { & taskkill.exe /F /T /PID $proc.Id 2>&1 | Out-Null } catch { try { $proc.Kill() } catch { } }
        try { [void]$proc.WaitForExit(5000) } catch { }
        $so = ""; $se = ""
        try { if ($outTask.Wait(3000)) { $so = [string]$outTask.Result } } catch { }
        try { if ($errTask.Wait(3000)) { $se = [string]$errTask.Result } } catch { }
        Log-Exec ("TIMEOUT " + $tmo + "s owner=" + $owner + " pid=" + $proc.Id + " cmd=" + $cmd.Substring(0, [Math]::Min(160, $cmd.Length)))
        Send-Json $res 504 @{ok=$false;timeout=$true;timeoutSec=$tmo;exitCode=-1;stdout=$so;stderr=($se + "`n[killed by bridge: exec exceeded ${tmo}s]")}
        return
      }

      $so = [string]$outTask.Result
      $se = [string]$errTask.Result
      if ($proc.ExitCode -ne 0) { Log-Exec ("exit=" + $proc.ExitCode + " owner=" + $owner + " sec=" + [Math]::Round($sw.Elapsed.TotalSeconds,1) + " cmd=" + $cmd.Substring(0, [Math]::Min(120, $cmd.Length))) }
      Send-Json $res 200 @{ok=$true;exitCode=$proc.ExitCode;stdout=$so;stderr=$se;elapsedSec=[Math]::Round($sw.Elapsed.TotalSeconds,1)}
      return
    } finally {
      if ($acquired) {
        $LockState.busy  = $false
        $LockState.owner = ""
        $LockState.since = ""
        $LockState.cmd   = ""
        try { [void]$ExecLock.Release() } catch { }
      }
    }
  }

  Send-Json $res 404 @{ok=$false;error="not found"}
} catch {
  try { Log-Exec ("ERROR " + (Mask-Secrets ([string]$_.Exception.Message))) } catch { }
  try { Send-Json $res 500 @{ok=$false;error="internal_error"} } catch { }
}
@@HERE_STRING_END@@

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.IgnoreWriteExceptions = $true
$listener.Start()
Write-Log ("start v2.1 hardened pid=" + $PID + " port=" + $Port + " pool=" + $PoolSize + " defTimeout=" + $DefTimeout + " license=" + ([bool]$LicenseCfg.Enabled))

$pool = [runspacefactory]::CreateRunspacePool(1, $PoolSize)
$pool.Open()
$running = New-Object System.Collections.ArrayList
$lastLogSizeCheck = Get-Date

while ($listener.IsListening) {
  try {
    $ctx = $listener.GetContext()
  } catch {
    Write-Log ("accept error: " + $_.Exception.Message)
    Start-Sleep -Milliseconds 300
    continue
  }
  try {
    $ps = [powershell]::Create()
    $ps.RunspacePool = $pool
    [void]$ps.AddScript($handler).AddArgument($ctx).AddArgument($Token).AddArgument($DefTimeout).AddArgument($MaxTimeout).AddArgument($LogFile).AddArgument($ExecLock).AddArgument($LockState).AddArgument($BridgeVersion).AddArgument($RenderKey).AddArgument($LicenseCfg).AddArgument($LicState).AddArgument($SecState).AddArgument($SecLock).AddArgument($LicensePaths)
    $h = $ps.BeginInvoke()
    [void]$running.Add([pscustomobject]@{ PS = $ps; Handle = $h })
  } catch {
    Write-Log ("dispatch error: " + $_.Exception.Message)
    try { $ctx.Response.StatusCode = 500; $ctx.Response.Close() } catch { }
  }

  if ($running.Count -gt 4) {
    for ($i = $running.Count - 1; $i -ge 0; $i--) {
      if ($running[$i].Handle.IsCompleted) {
        try { [void]$running[$i].PS.EndInvoke($running[$i].Handle) } catch { }
        try { $running[$i].PS.Dispose() } catch { }
        $running.RemoveAt($i)
      }
    }
  }

  if (((Get-Date) - $lastLogSizeCheck).TotalMinutes -ge 30) {
    $lastLogSizeCheck = Get-Date
    try {
      $fi = Get-Item $LogFile -ErrorAction SilentlyContinue
      if ($fi -and $fi.Length -gt 300000) { Set-Content -Path $LogFile -Value (Get-Content $LogFile -Tail 600) -Encoding UTF8 }
    } catch { }
  }
}

Write-Log "listener stopped"
'@

$WatchdogTemplate = @'
# Pickle PC bridge watchdog v2
# Runs every 2 minutes (Task Scheduler: PicklePCWatchdog). Fixes two failure modes:
#  1) bridge process alive but wedged  -> real /ping check (Bearer, 3s) instead of just port listen;
#     on 3 consecutive failures kill the listener and restart the PicklePCBridge task.
#  2) after reboot Tailscale lost its state and the funnel config disappeared
#     -> check the Tailscale service, `tailscale status`, `tailscale up`, then re-apply
#        `tailscale funnel --bg 8787`; finally verify the public /ping end-to-end.
# The public URL is NOT hard-coded. It is read from public-url.txt (written by the installer)
# or resolved live from `tailscale status --json` (Self.DNSName) / `tailscale funnel status`.
$ErrorActionPreference = 'Continue'
$log    = 'C:\pickle-bridge\watchdog.log'
$root   = 'C:\pickle-bridge'
$port   = 8787
$ts     = 'C:\Program Files\Tailscale\tailscale.exe'
if (-not (Test-Path $ts)) {
  $c = Get-Command 'tailscale.exe' -ErrorAction SilentlyContinue
  if ($c) { $ts = $c.Source }
}
$local  = 'http://127.0.0.1:' + $port + '/ping'
$token  = ''
try { $token = (Get-Content (Join-Path $root 'token.txt') -Raw).Trim() } catch { }

function Get-PublicBase {
  try {
    $p = Join-Path $root 'public-url.txt'
    if (Test-Path $p) {
      $u = ([string](Get-Content $p -Raw)).Trim()
      if ($u -match '^https://[A-Za-z0-9\.\-]+\.ts\.net') { return $u.TrimEnd('/') }
    }
  } catch { }
  try {
    $raw = (& $ts status --json 2>$null | Out-String)
    if ($raw) {
      $j = $raw | ConvertFrom-Json
      if ($j.Self -and $j.Self.DNSName) {
        $dns = ([string]$j.Self.DNSName).Trim().TrimEnd('.')
        if ($dns) { return ('https://' + $dns) }
      }
    }
  } catch { }
  try {
    $f = (& $ts funnel status 2>&1 | Out-String)
    $m = [regex]::Match($f, 'https://[A-Za-z0-9\.\-]+\.ts\.net')
    if ($m.Success) { return $m.Value }
  } catch { }
  return ''
}
$pubBase = Get-PublicBase
$public  = ''
if ($pubBase) { $public = $pubBase.TrimEnd('/') + '/ping' }

function Log([string]$m) {
  try { Add-Content -Path $log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $m) -Encoding UTF8 } catch { }
}
function Compact([string]$s) {
  if (-not $s) { return '' }
  $s = ($s -replace '\s+', ' ').Trim()
  if ($s.Length -gt 260) { return $s.Substring(0, 260) + '..' }
  return $s
}
function Test-BridgePing([string]$url, [int]$timeoutSec) {
  if (-not $url) { return $false }
  try {
    $r = Invoke-WebRequest -Uri $url -Headers @{ Authorization = "Bearer $token" } -TimeoutSec $timeoutSec -UseBasicParsing -ErrorAction Stop
    if ([int]$r.StatusCode -ne 200) { return $false }
    return ($r.Content -match '"ok"\s*:\s*true')
  } catch { return $false }
}

# ---------- 1) bridge health: real /ping, 3 consecutive attempts ----------
$localOk = $false
for ($i = 1; $i -le 3; $i++) {
  if (Test-BridgePing $local 3) { $localOk = $true; break }
  if ($i -lt 3) { Start-Sleep -Seconds 2 }
}

if (-not $localOk) {
  Log 'HEALTH: local /ping failed 3x (3s each) -> restart bridge'
  # NOTE: HttpListener listens through http.sys, so Get-NetTCPConnection reports PID 4 (System)
  # for 8787. The real process is the powershell running pc-bridge.ps1 -> target that.
  $pids = @()
  try {
    $pids = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like '*-File*pc-bridge.ps1*' -and $_.CommandLine -notlike '*watch-bridge*' -and $_.CommandLine -notlike '*restart-bridge*' } | Select-Object -ExpandProperty ProcessId)
  } catch { }
  if ($pids.Count -eq 0) {
    try { $pids = @(Get-NetTCPConnection -LocalPort 8787 -State Listen -ErrorAction Stop | Select-Object -ExpandProperty OwningProcess -Unique | Where-Object { $_ -gt 4 }) } catch { }
  }
  Log ('HEALTH: bridge pids=[' + ($pids -join ',') + ']')
  foreach ($procId in $pids) {
    Log ('HEALTH: kill pid ' + $procId)
    try { & taskkill.exe /F /PID $procId 2>&1 | Out-Null } catch { }
  }
  try { Stop-ScheduledTask -TaskName 'PicklePCBridge' -ErrorAction Stop } catch { }
  Start-Sleep -Seconds 2
  try {
    Start-ScheduledTask -TaskName 'PicklePCBridge' -ErrorAction Stop
    Log 'HEALTH: Start-ScheduledTask PicklePCBridge'
  } catch { Log ('HEALTH: start task FAIL: ' + $_.Exception.Message) }
  for ($i = 1; $i -le 12; $i++) {
    Start-Sleep -Seconds 3
    if (Test-BridgePing $local 3) { $localOk = $true; break }
  }
  Log ('HEALTH: after restart local /ping=' + $localOk)
}

# ---------- 2) Tailscale service / login state ----------
try {
  $svc = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
  if (-not $svc) {
    Log 'TS: service Tailscale not found'
  } else {
    if ($svc.StartType -ne 'Automatic') {
      Log ('TS: StartType=' + $svc.StartType + ' -> set Automatic')
      try { Set-Service -Name Tailscale -StartupType Automatic -ErrorAction Stop; Log 'TS: StartType -> Automatic' }
      catch { Log ('TS: set StartType FAIL: ' + $_.Exception.Message) }
    }
    if ($svc.Status -ne 'Running') {
      Log ('TS: service status=' + $svc.Status + ' -> Start-Service')
      try { Start-Service -Name Tailscale -ErrorAction Stop; Start-Sleep -Seconds 6 }
      catch { Log ('TS: start service FAIL: ' + $_.Exception.Message) }
    }
  }
} catch { Log ('TS: service check error: ' + $_.Exception.Message) }

$statusExit = 0
$statusOut  = ''
try { $statusOut = (& $ts status 2>&1 | Out-String); $statusExit = $LASTEXITCODE } catch { $statusExit = -1; $statusOut = [string]$_ }
if ($statusExit -ne 0 -or $statusOut -match 'Logged out|NeedsLogin|NoState|stopped|not running') {
  Log ('TS: status bad exit=' + $statusExit + ' out=' + (Compact $statusOut))
  try { $upOut = (& $ts up 2>&1 | Out-String); $upExit = $LASTEXITCODE } catch { $upExit = -1; $upOut = [string]$_ }
  Log ('TS: tailscale up exit=' + $upExit + ' out=' + (Compact $upOut))
  Start-Sleep -Seconds 6
  try { $statusOut = (& $ts status 2>&1 | Out-String); $statusExit = $LASTEXITCODE } catch { $statusExit = -1 }
  Log ('TS: after up exit=' + $statusExit + ' out=' + (Compact $statusOut))
}

# ---------- 3) funnel config points at 127.0.0.1:8787 ----------
$funnelOk = $false
try {
  $f = (& $ts funnel status 2>&1 | Out-String)
  $funnelOk = ($f -match ('127\.0\.0\.1:' + $port))
  if (-not $funnelOk) { Log ('TS: funnel config missing -> re-assert. out=' + (Compact $f)) }
} catch { Log ('TS: funnel status error: ' + $_.Exception.Message) }

if (-not $funnelOk) {
  for ($i = 1; $i -le 2; $i++) {
    try { $fo = (& $ts funnel --bg $port 2>&1 | Out-String); $fe = $LASTEXITCODE } catch { $fe = -1; $fo = [string]$_ }
    Log ('TS: funnel --bg try' + $i + ' exit=' + $fe + ' out=' + (Compact $fo))
    if ($fe -eq 0) { break }
    Start-Sleep -Seconds 3
  }
}

# ---------- 4) end-to-end public check ----------
if ($localOk) {
  if (-not $public) {
    $pubBase = Get-PublicBase
    if ($pubBase) { $public = $pubBase.TrimEnd('/') + '/ping' }
  }
  if ((-not $public) -or (-not (Test-BridgePing $public 8))) {
    Log ('E2E: public /ping FAIL url=' + $public + ' -> re-assert funnel')
    try { $fo = (& $ts funnel --bg $port 2>&1 | Out-String); $fe = $LASTEXITCODE } catch { $fe = -1; $fo = [string]$_ }
    Log ('E2E: funnel re-assert exit=' + $fe + ' out=' + (Compact $fo))
    Start-Sleep -Seconds 5
    Log ('E2E: public /ping after re-assert=' + (Test-BridgePing $public 8))
  }
} else {
  Log 'E2E: skipped (local bridge still down)'
}

# ---------- keep the log small ----------
try {
  $fi = Get-Item $log -ErrorAction SilentlyContinue
  if ($fi -and $fi.Length -gt 200000) { Set-Content -Path $log -Value (Get-Content $log -Tail 400) -Encoding UTF8 }
} catch { }
'@

$RestartTemplate = @'
# restart-bridge.ps1
# Restarts the Pickle PC bridge safely from a DETACHED process, so the /exec request that
# asked for the restart is not killed together with the bridge.
#  - if C:\pickle-bridge\pc-bridge.ps1.new exists it is deployed (old file backed up)
#  - stops the task / kills the listener on 8787, starts PicklePCBridge again
#  - verifies local /ping (Bearer, 3s); if the new server does not come up, restores the
#    backup and starts that instead (never leaves the PC without a bridge)
#  - finally re-asserts the Tailscale funnel and checks the public /ping
# The public URL is NOT hard-coded. It is read from public-url.txt (written by the installer)
# or resolved live from `tailscale status --json` (Self.DNSName) / `tailscale funnel status`.
$ErrorActionPreference = 'Continue'
$root   = 'C:\pickle-bridge'
$log    = Join-Path $root 'bridge.log'
$port   = 8787
$local  = 'http://127.0.0.1:' + $port + '/ping'
$ts     = 'C:\Program Files\Tailscale\tailscale.exe'
if (-not (Test-Path $ts)) {
  $c = Get-Command 'tailscale.exe' -ErrorAction SilentlyContinue
  if ($c) { $ts = $c.Source }
}
$token  = ''
try { $token = (Get-Content (Join-Path $root 'token.txt') -Raw).Trim() } catch { }

function Get-PublicBase {
  try {
    $p = Join-Path $root 'public-url.txt'
    if (Test-Path $p) {
      $u = ([string](Get-Content $p -Raw)).Trim()
      if ($u -match '^https://[A-Za-z0-9\.\-]+\.ts\.net') { return $u.TrimEnd('/') }
    }
  } catch { }
  try {
    $raw = (& $ts status --json 2>$null | Out-String)
    if ($raw) {
      $j = $raw | ConvertFrom-Json
      if ($j.Self -and $j.Self.DNSName) {
        $dns = ([string]$j.Self.DNSName).Trim().TrimEnd('.')
        if ($dns) { return ('https://' + $dns) }
      }
    }
  } catch { }
  try {
    $f = (& $ts funnel status 2>&1 | Out-String)
    $m = [regex]::Match($f, 'https://[A-Za-z0-9\.\-]+\.ts\.net')
    if ($m.Success) { return $m.Value }
  } catch { }
  return ''
}
$pubBase = Get-PublicBase
$public  = ''
if ($pubBase) { $public = $pubBase.TrimEnd('/') + '/ping' }

function Log([string]$m) {
  try { Add-Content -Path $log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  [restart] ' + $m) -Encoding UTF8 } catch { }
}
function Test-Ping([string]$url, [int]$timeoutSec) {
  try {
    $r = Invoke-WebRequest -Uri $url -Headers @{ Authorization = "Bearer $token" } -TimeoutSec $timeoutSec -UseBasicParsing -ErrorAction Stop
    if ([int]$r.StatusCode -ne 200) { return $false }
    return ($r.Content -match '"ok"\s*:\s*true')
  } catch { return $false }
}
function Wait-Ping([int]$seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    if (Test-Ping $local 3) { return $true }
    Start-Sleep -Seconds 2
  }
  return $false
}
function Get-BridgePids {
  $pids = @()
  try {
    $pids = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like '*-File*pc-bridge.ps1*' -and $_.CommandLine -notlike '*watch-bridge*' -and $_.CommandLine -notlike '*restart-bridge*' } | Select-Object -ExpandProperty ProcessId)
  } catch { }
  return $pids
}
function Stop-Bridge {
  try { Stop-ScheduledTask -TaskName 'PicklePCBridge' -ErrorAction Stop } catch { }
  $pids = Get-BridgePids
  Log ('stop: bridge pids=[' + ($pids -join ',') + ']')
  foreach ($procId in $pids) {
    try { & taskkill.exe /F /PID $procId 2>&1 | Out-Null } catch { }
  }
  for ($i = 0; $i -lt 12; $i++) {
    if ((Get-BridgePids).Count -eq 0) { break }
    Start-Sleep -Seconds 1
  }
  Start-Sleep -Milliseconds 500
}
function Start-Bridge {
  try { Start-ScheduledTask -TaskName 'PicklePCBridge' -ErrorAction Stop; Log 'start: PicklePCBridge' }
  catch { Log ('start task FAIL: ' + $_.Exception.Message) }
}

Log '=== restart requested (detached) ==='
Start-Sleep -Seconds 3

$stamp  = Get-Date -Format 'yyyyMMdd-HHmmss'
$target = Join-Path $root 'pc-bridge.ps1'
$staged = Join-Path $root 'pc-bridge.ps1.new'
$backup = Join-Path $root ('pc-bridge.ps1.bak-' + $stamp)
$deployed = $false
if (Test-Path $staged) {
  try {
    Copy-Item -Path $target -Destination $backup -Force
    Move-Item -Path $staged -Destination $target -Force
    $deployed = $true
    Log ('deploy: ' + $backup + ' <- old, staged server installed')
  } catch { Log ('deploy FAIL: ' + $_.Exception.Message) }
}

Stop-Bridge
Start-Bridge
$ok = Wait-Ping 90
Log ('after start (new server=' + $deployed + ') local /ping=' + $ok)

if (-not $ok -and $deployed -and (Test-Path $backup)) {
  Log 'ROLLBACK: new server did not answer -> restore backup'
  Stop-Bridge
  try { Copy-Item -Path $backup -Destination $target -Force; Log ('rollback: restored ' + $backup) } catch { Log ('rollback FAIL: ' + $_.Exception.Message) }
  Start-Bridge
  $ok = Wait-Ping 60
  Log ('after rollback local /ping=' + $ok)
}

if ($ok) {
  try { $fo = (& $ts funnel --bg $port 2>&1 | Out-String); Log ('funnel re-assert exit=' + $LASTEXITCODE + ' out=' + (($fo -replace '\s+', ' ').Trim())) } catch { Log ('funnel error: ' + $_.Exception.Message) }
  Start-Sleep -Seconds 2
  if ($public) { Log ('public /ping=' + (Test-Ping $public 10)) } else { Log 'public /ping skipped (no public url)' }
}
Log '=== restart done ==='
'@



# ============================================================================
#  자가진단·복구 도구 (diagnose-bridge.ps1) 와 실행 런처 (브릿지-점검-복구.bat) 템플릿
#  설치 시 C:\pickle-bridge\ 로 저장되고, 바탕화면에 바로가기를 만듭니다.
# ============================================================================
$DiagnoseTemplate = @'
param([switch]$Headless)

# ============================================================================
#  BuilderStudioLab · Pickle PC Bridge - 자가진단 · 원클릭 복구 (diagnose-bridge.ps1)
#  - 4가지 자동 점검: ① 브릿지 엔진 프로세스 ② 작업 스케줄러 ③ Tailscale 로그인·Funnel
#    ④ 로컬·공개 /ping, /lock 응답
#  - 버튼: [🔄 다시 점검] [🔧 원클릭 복구 실행] [📋 연결 정보 다시 복사] [닫기]
#  - 콘솔 점검:  powershell -NoProfile -ExecutionPolicy Bypass -File diagnose-bridge.ps1 -Headless
# ============================================================================
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$Root          = 'C:\pickle-bridge'
$Port          = 8787
$LocalBase     = 'http://127.0.0.1:' + $Port
$TaskBridge    = 'PicklePCBridge'
$TaskWatchdog  = 'PicklePCWatchdog'
$BridgeVersion = 'v2.1'
$InfoFile      = Join-Path $Root 'AI-연결정보.txt'

$script:DiagUi     = $null
$script:DiagClosed = $false
$script:DiagBusy   = $false

# ---------------------------------------------------------------- 공통 도우미
function Get-DiagColor {
  param([string]$Hex)
  try { return [System.Drawing.ColorTranslator]::FromHtml($Hex) } catch { return [System.Drawing.Color]::Black }
}

function Pump-Diag {
  try { [System.Windows.Forms.Application]::DoEvents() } catch { }
}

function Get-DiagToken {
  try {
    $p = Join-Path $Root 'token.txt'
    if (-not (Test-Path $p)) { return '' }
    return ([string](Get-Content $p -Raw)).Trim()
  } catch { return '' }
}

function Get-DiagPublicBase {
  try {
    $p = Join-Path $Root 'public-url.txt'
    if (Test-Path $p) {
      $u = ([string](Get-Content $p -Raw)).Trim()
      if ($u -match '^https?://[A-Za-z0-9\.\-]+') { return $u.TrimEnd('/') }
    }
  } catch { }
  return ''
}

function Find-DiagTailscale {
  $cands = @()
  if ($env:ProgramFiles) { $cands += (Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe') }
  $pf86 = ${env:ProgramFiles(x86)}
  if ($pf86) { $cands += (Join-Path $pf86 'Tailscale\tailscale.exe') }
  foreach ($c in $cands) { if ($c -and (Test-Path $c)) { return $c } }
  try {
    $cmd = Get-Command 'tailscale.exe' -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return $cmd.Source }
  } catch { }
  return $null
}

function Get-DiagBridgePids {
  $pids = @()
  try {
    $pids = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like '*-File*pc-bridge.ps1*' -and $_.CommandLine -notlike '*watch-bridge*' -and $_.CommandLine -notlike '*restart-bridge*' } |
      Select-Object -ExpandProperty ProcessId)
  } catch { }
  return $pids
}

function Invoke-DiagGet {
  param([string]$Url, [string]$Token, [int]$TimeoutSec = 5)
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  $r = @{ Ok = $false; Status = 0; Body = ''; Ms = 0; Error = ''; Json = $null }
  try {
    $resp = Invoke-WebRequest -Uri $Url -Headers @{ Authorization = ('Bearer ' + $Token) } -TimeoutSec $TimeoutSec -UseBasicParsing -ErrorAction Stop
    $r.Status = [int]$resp.StatusCode
    $r.Body = [string]$resp.Content
    $r.Ok = (($r.Status -ge 200) -and ($r.Status -lt 300))
    try { if ($r.Body) { $r.Json = $r.Body | ConvertFrom-Json } } catch { }
  } catch {
    $r.Error = [string]$_.Exception.Message
    try {
      if ($_.Exception.Response -and $_.Exception.Response.StatusCode) { $r.Status = [int]$_.Exception.Response.StatusCode }
    } catch { }
    if (($r.Status -eq 0) -and ($r.Error -match 'HTTP (\d{3})')) { try { $r.Status = [int]$Matches[1] } catch { } }
  }
  $sw.Stop()
  $r.Ms = [int]$sw.ElapsedMilliseconds
  return $r
}

function Format-DiagElapsed {
  param([string]$Since)
  try {
    $t0 = [datetime]::Parse($Since)
    $sec = [int][Math]::Max(0, ((Get-Date) - $t0).TotalSeconds)
    if ($sec -ge 3600) { return ([int][Math]::Floor($sec / 3600)).ToString() + '시간 ' + [int][Math]::Floor(($sec % 3600) / 60).ToString() + '분' }
    if ($sec -ge 60) { return [int][Math]::Floor($sec / 60).ToString() + '분 ' + ($sec % 60).ToString() + '초' }
    return $sec.ToString() + '초'
  } catch { return '' }
}

# ---------------------------------------------------------------- 4가지 점검
function Get-DiagCheck1 {
  $pids = Get-DiagBridgePids
  $pcFile = Join-Path $Root 'pc-bridge.ps1'
  if ($pids.Count -gt 0) {
    $d = '실행 중 · PID ' + ($pids -join ', ') + ' · pc-bridge.ps1 (' + $BridgeVersion + ')'
    if (-not (Test-Path $pcFile)) { $d = '실행 중 · PID ' + ($pids -join ', ') + ' · pc-bridge.ps1 파일 없음' }
    return [pscustomobject]@{ Id = 1; Title = '브릿지 엔진 프로세스'; Ok = $true; Detail = $d }
  }
  if (-not (Test-Path $pcFile)) {
    $why = '브릿지 프로세스가 없고 ' + $pcFile + ' 파일도 없습니다. setup.ps1을 다시 실행해 주세요.'
  } else {
    $why = '브릿지 프로세스가 실행 중이 아닙니다. [원클릭 복구 실행]으로 다시 시작하세요.'
  }
  return [pscustomobject]@{ Id = 1; Title = '브릿지 엔진 프로세스'; Ok = $false; Detail = $why }
}

function Get-DiagCheck2 {
  $details = @()
  $ok = $true
  $missing = $false
  $disabled = $false
  foreach ($nm in @($TaskBridge, $TaskWatchdog)) {
    $t = $null
    try { $t = Get-ScheduledTask -TaskName $nm -ErrorAction SilentlyContinue } catch { $t = $null }
    if ($null -eq $t) { $ok = $false; $missing = $true; $details += ($nm + ': 없음'); continue }
    $st = ''
    try { $st = [string]$t.State } catch { }
    if ($st -eq 'Disabled') { $ok = $false; $disabled = $true; $details += ($nm + ': 사용 안 함(Disabled)') }
    elseif ($st -eq 'Running') { $details += ($nm + ': 실행 중') }
    elseif ($st -eq 'Ready') { $details += ($nm + ': 등록·대기(Ready)') }
    elseif ($st) { $details += ($nm + ': ' + $st) }
    else { $details += ($nm + ': 등록됨') }
  }
  $detail = ($details -join ' · ')
  if ($missing) { $detail = $detail + ' — setup.ps1을 다시 실행해 작업을 다시 등록하세요' }
  elseif ($disabled) { $detail = $detail + ' — [원클릭 복구 실행]으로 다시 사용으로 바꿉니다' }
  return [pscustomobject]@{ Id = 2; Title = '작업 스케줄러 등록·상태'; Ok = $ok; Detail = $detail }
}

function Get-DiagCheck3 {
  $ts = Find-DiagTailscale
  if (-not $ts) {
    return [pscustomobject]@{ Id = 3; Title = 'Tailscale 로그인 · Funnel'; Ok = $false; Detail = 'Tailscale을 찾을 수 없습니다. 설치되어 있는지 확인해 주세요.' }
  }
  $state = ''
  $dns = ''
  try {
    $raw = (& $ts status --json 2>$null | Out-String)
    if ($raw -and $raw.Trim()) {
      try {
        $j = $raw | ConvertFrom-Json
        if ($j -and $j.BackendState) { $state = [string]$j.BackendState }
        if ($j -and $j.Self -and $j.Self.DNSName) { $dns = ([string]$j.Self.DNSName).Trim().TrimEnd('.') }
      } catch { }
    }
  } catch { }
  if (-not $state) {
    try {
      $txt = (& $ts status 2>&1 | Out-String)
      if ($txt -match 'Logged out|NeedsLogin|NoState|stopped|not running') { $state = 'NeedsLogin' }
      elseif ($txt -match '100\.') { $state = 'Running' }
    } catch { }
  }
  $funnelOn = $false
  $funnelUrl = ''
  try {
    $f = (& $ts funnel status 2>&1 | Out-String)
    if ($f -match ('127\.0\.0\.1:' + $Port)) { $funnelOn = $true }
    $m = [regex]::Match($f, 'https://[A-Za-z0-9\.\-]+\.ts\.net')
    if ($m.Success) { $funnelUrl = $m.Value }
  } catch { }
  if ($state -eq 'Running') {
    if ($funnelOn) {
      $who = ''
      if ($dns) { $who = $dns + ' · ' }
      $u = ''
      if ($funnelUrl) { $u = ' · ' + $funnelUrl }
      return [pscustomobject]@{ Id = 3; Title = 'Tailscale 로그인 · Funnel'; Ok = $true; Detail = ('로그인됨 · ' + $who + 'Funnel ON → 127.0.0.1:' + $Port + $u) }
    }
    return [pscustomobject]@{ Id = 3; Title = 'Tailscale 로그인 · Funnel'; Ok = $false; Detail = 'Tailscale 로그인은 되어 있지만 Funnel이 꺼져 있습니다 — [원클릭 복구 실행]으로 재연결하세요.' }
  }
  $stTxt = ''
  if ($state) { $stTxt = ' (' + $state + ')' }
  return [pscustomobject]@{ Id = 3; Title = 'Tailscale 로그인 · Funnel'; Ok = $false; Detail = ('Tailscale 로그인이 필요합니다' + $stTxt + ' — Tailscale 앱에서 로그인하세요.') }
}

function Get-DiagCheck4 {
  $token = Get-DiagToken
  $pub = Get-DiagPublicBase
  if (-not $token) {
    return [pscustomobject]@{ Id = 4; Title = '로컬 · 공개 /ping, /lock 응답'; Ok = $false; Detail = ('token.txt를 읽지 못했습니다 (' + (Join-Path $Root 'token.txt') + ') — 설치 폴더를 확인하세요.') }
  }
  if (-not $pub) {
    $ts = Find-DiagTailscale
    if ($ts) {
      try {
        $f = (& $ts funnel status 2>&1 | Out-String)
        $m = [regex]::Match($f, 'https://[A-Za-z0-9\.\-]+\.ts\.net')
        if ($m.Success) { $pub = $m.Value }
      } catch { }
    }
  }
  $local = Invoke-DiagGet -Url ($LocalBase + '/ping') -Token $token -TimeoutSec 4
  $lock = $null
  if ($local.Ok) { $lock = Invoke-DiagGet -Url ($LocalBase + '/lock') -Token $token -TimeoutSec 4 }
  $pubRes = $null
  if ($pub) { $pubRes = Invoke-DiagGet -Url ($pub + '/ping') -Token $token -TimeoutSec 8 }

  $parts = @()
  if ($local.Ok) { $parts += ('로컬 200 (' + $local.Ms + 'ms)') }
  elseif ($local.Status -eq 401) { $parts += '로컬 401 토큰 불일치' }
  else { $parts += '로컬 응답 없음' }

  if (-not $pub) { $parts += '공개 주소 없음 (public-url.txt)' }
  elseif ($pubRes -and $pubRes.Ok) { $parts += ('공개 200 (' + $pubRes.Ms + 'ms)') }
  elseif ($pubRes -and $pubRes.Status -eq 401) { $parts += '공개 401 토큰 불일치' }
  else { $parts += ('공개 응답 없음 (' + $pub + ')') }

  $lockOk = $false
  if ($lock -and $lock.Ok) {
    $lockOk = $true
    $busy = $false
    $owner = ''
    $since = ''
    try {
      if ($lock.Json) {
        if ($lock.Json.PSObject.Properties['busy']) { $busy = [bool]$lock.Json.busy }
        if ($lock.Json.PSObject.Properties['owner']) { $owner = [string]$lock.Json.owner }
        if ($lock.Json.PSObject.Properties['since']) { $since = [string]$lock.Json.since }
      }
    } catch { }
    if ($busy) {
      $el = Format-DiagElapsed $since
      if ($el) { $el = ', ' + $el + ' 경과' }
      if (-not $owner) { $owner = '?' }
      $parts += ('/lock 작업 중 (owner: ' + $owner + $el + ')')
    } else {
      $parts += '/lock 대기 중'
    }
  } elseif ($local.Ok) {
    if ($lock -and $lock.Status -eq 401) { $parts += '/lock 401 토큰 불일치' } else { $parts += '/lock 응답 없음' }
  } else {
    $parts += '/lock 확인 불가'
  }

  $ok = ($local.Ok -and ($null -ne $pubRes) -and $pubRes.Ok -and $lockOk)
  $detail = ($parts -join ' · ')
  if (-not $ok) { $detail = $detail + ' — [원클릭 복구 실행]으로 브릿지·Funnel을 다시 연결하세요.' }
  return [pscustomobject]@{ Id = 4; Title = '로컬 · 공개 /ping, /lock 응답'; Ok = $ok; Detail = $detail }
}

function Get-DiagAll {
  param($Ui = $null)
  $checks = @('Get-DiagCheck1', 'Get-DiagCheck2', 'Get-DiagCheck3', 'Get-DiagCheck4')
  $results = @()
  $n = 0
  foreach ($fn in $checks) {
    $n++
    if ($Ui) { try { Set-DiagCardPending $Ui $n } catch { } }
    Pump-Diag
    $r = $null
    try { $r = & $fn } catch { $r = [pscustomobject]@{ Id = $n; Title = '점검 ' + $n; Ok = $false; Detail = ('점검 중 오류: ' + $_.Exception.Message) } }
    if ($null -eq $r) { $r = [pscustomobject]@{ Id = $n; Title = '점검 ' + $n; Ok = $false; Detail = '점검 결과가 없습니다.' } }
    $results += $r
    if ($Ui) { try { Set-DiagCardResult $Ui $n $r } catch { } }
    Pump-Diag
  }
  return $results
}

# ---------------------------------------------------------------- 원클릭 복구
function Invoke-DiagRepair {
  param([scriptblock]$OnStep = $null)
  $say = { param([string]$m) if ($null -ne $OnStep) { try { & $OnStep $m } catch { } } }

  # 1) 작업 스케줄러 작업이 사용 안 함이면 다시 사용
  & $say '작업 스케줄러 상태 확인...'
  foreach ($nm in @($TaskBridge, $TaskWatchdog)) {
    try { Enable-ScheduledTask -TaskName $nm -ErrorAction SilentlyContinue | Out-Null } catch { }
  }

  # 2) Tailscale 서비스 확인
  & $say 'Tailscale 서비스 확인...'
  try {
    $svc = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Running') {
      & $say 'Tailscale 서비스 시작...'
      try { Start-Service -Name 'Tailscale' -ErrorAction Stop; Start-Sleep -Seconds 3 } catch { }
    }
  } catch { }

  # 3) 브릿지 재시작 (restart-bridge.ps1 우선, 없으면 작업 스케줄러/직접 실행)
  $restartPath  = Join-Path $Root 'restart-bridge.ps1'
  $pcBridgePath = Join-Path $Root 'pc-bridge.ps1'
  if (Test-Path $restartPath) {
    & $say '브릿지 재시작 중 (restart-bridge.ps1)...'
    try {
      $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', $restartPath) -WindowStyle Hidden -PassThru
      $deadline = (Get-Date).AddSeconds(150)
      while ($p -and (-not $p.HasExited) -and ((Get-Date) -lt $deadline)) {
        Pump-Diag
        Start-Sleep -Milliseconds 150
      }
    } catch { }
  } else {
    & $say '작업 스케줄러로 브릿지 재시작...'
    try {
      try { Stop-ScheduledTask -TaskName $TaskBridge -ErrorAction SilentlyContinue } catch { }
      $pids = Get-DiagBridgePids
      foreach ($procId in $pids) { try { & taskkill.exe /F /PID $procId 2>&1 | Out-Null } catch { } }
      Start-Sleep -Milliseconds 500
      $started = $false
      try { Start-ScheduledTask -TaskName $TaskBridge -ErrorAction Stop; $started = $true } catch { }
      if ((-not $started) -and (Test-Path $pcBridgePath)) {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $pcBridgePath) -WindowStyle Hidden | Out-Null
      }
    } catch { }
    & $say '브릿지 응답 대기 중...'
    $tk = Get-DiagToken
    for ($i = 0; $i -lt 30; $i++) {
      Pump-Diag
      if ($tk) {
        $r = Invoke-DiagGet -Url ($LocalBase + '/ping') -Token $tk -TimeoutSec 3
        if ($r.Ok) { break }
      }
      Start-Sleep -Seconds 2
    }
  }

  # 4) Tailscale Funnel 재연결
  & $say 'Tailscale Funnel 재연결 중...'
  try {
    $ts = Find-DiagTailscale
    if ($ts) {
      try { $fo = (& $ts funnel --bg $Port 2>&1 | Out-String) } catch { }
    }
  } catch { }

  & $say '재점검 준비...'
  Start-Sleep -Milliseconds 300
}

# ---------------------------------------------------------------- GUI
function Set-DiagButtonEmoji {
  param($Button, [string]$Size = '')
  if ($null -eq $Button) { return }
  try {
    $pt = [float]$Button.Font.Size
    if ($Size) { try { $pt = [float]$Size } catch { } }
    $Button.Font = New-Object System.Drawing.Font('Segoe UI Emoji', $pt, [System.Drawing.FontStyle]::Bold)
    $Button.UseCompatibleTextRendering = $true
  } catch { }
}

function New-DiagButton {
  param([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Back = '#2563EB', [string]$Fore = '#FFFFFF', [double]$Size = 10.5)
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $Text
  $b.Location = New-Object System.Drawing.Point($X, $Y)
  $b.Size = New-Object System.Drawing.Size($W, $H)
  $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
  $b.FlatAppearance.BorderSize = 0
  $b.BackColor = Get-DiagColor $Back
  $b.ForeColor = Get-DiagColor $Fore
  $b.FlatAppearance.MouseOverBackColor = Get-DiagColor $Back
  $b.FlatAppearance.MouseDownBackColor = Get-DiagColor $Back
  $b.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]$Size, [System.Drawing.FontStyle]::Bold)
  $b.Cursor = [System.Windows.Forms.Cursors]::Hand
  $b.UseVisualStyleBackColor = $false
  return $b
}

function Copy-DiagText {
  param([string]$Text)
  if ([string]::IsNullOrEmpty($Text)) { return $false }
  try { [System.Windows.Forms.Clipboard]::SetText($Text); return $true } catch { }
  try { Set-Clipboard -Value $Text -ErrorAction Stop; return $true } catch { }
  try {
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Text))
    $cmd = "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Clipboard]::SetText([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('" + $b64 + "')))"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmd))
    & powershell.exe -NoProfile -Sta -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { return $true }
  } catch { }
  return $false
}

function Set-DiagBusy {
  param($Ui, [bool]$Busy)
  $script:DiagBusy = $Busy
  if ($null -eq $Ui) { return }
  try {
    $Ui.BtnRecheck.Enabled = (-not $Busy)
    $Ui.BtnRepair.Enabled = (-not $Busy)
    $Ui.BtnCopy.Enabled = (-not $Busy)
  } catch { }
}

function Set-DiagCardPending {
  param($Ui, [int]$Index)
  try {
    $c = $Ui.Cards[$Index - 1]
    $c.Bar.BackColor = Get-DiagColor '#2563EB'
    $c.Badge.Text = '확인 중'
    $c.Badge.BackColor = Get-DiagColor '#2563EB'
    $c.Detail.Text = '점검 중...'
    $c.Detail.ForeColor = Get-DiagColor '#64748B'
  } catch { }
}

function Set-DiagCardResult {
  param($Ui, [int]$Index, $Result)
  try {
    $c = $Ui.Cards[$Index - 1]
    if ($Result.Ok) {
      $c.Bar.BackColor = Get-DiagColor '#16A34A'
      $c.Badge.Text = '정상'
      $c.Badge.BackColor = Get-DiagColor '#16A34A'
      $c.Detail.ForeColor = Get-DiagColor '#475569'
    } else {
      $c.Bar.BackColor = Get-DiagColor '#DC2626'
      $c.Badge.Text = '오류·주의'
      $c.Badge.BackColor = Get-DiagColor '#DC2626'
      $c.Detail.ForeColor = Get-DiagColor '#B91C1C'
    }
    $c.Detail.Text = [string]$Result.Detail
    $c.Title.Text = [string]$Result.Title
  } catch { }
}

function Update-DiagAll {
  param($Ui)
  if ($null -eq $Ui) { return @() }
  Set-DiagBusy $Ui $true
  try {
    $Ui.StatusLabel.Text = '점검 중...'
    $Ui.StatusLabel.ForeColor = Get-DiagColor '#2563EB'
  } catch { }
  Pump-Diag
  $results = @(Get-DiagAll -Ui $Ui)
  $okCount = @($results | Where-Object { $_.Ok }).Count
  $stamp = Get-Date -Format 'HH:mm:ss'
  try {
    if ($okCount -eq $results.Count) {
      $Ui.StatusLabel.Text = ('마지막 점검 ' + $stamp + ' · 정상 ' + $okCount + '/' + $results.Count + ' — 모든 점검이 정상입니다')
      $Ui.StatusLabel.ForeColor = Get-DiagColor '#16A34A'
    } else {
      $Ui.StatusLabel.Text = ('마지막 점검 ' + $stamp + ' · 정상 ' + $okCount + '/' + $results.Count + ' — [원클릭 복구 실행]으로 복구하세요')
      $Ui.StatusLabel.ForeColor = Get-DiagColor '#DC2626'
    }
  } catch { }
  Set-DiagBusy $Ui $false
  Pump-Diag
  return $results
}

function New-DiagnoseUi {
  try { [void][System.Reflection.Assembly]::LoadWithPartialName('System.Windows.Forms') } catch { }
  try { [void][System.Reflection.Assembly]::LoadWithPartialName('System.Drawing') } catch { }
  try { [System.Windows.Forms.Application]::EnableVisualStyles() } catch { }

  $ui = @{ Cards = @(); Results = @() }
  $ui.Form = New-Object System.Windows.Forms.Form
  $ui.Form.Text = 'BuilderStudioLab · 내 PC 브릿지 점검·복구'
  $ui.Form.ClientSize = New-Object System.Drawing.Size(820, 640)
  $ui.Form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
  $ui.Form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
  $ui.Form.MaximizeBox = $false
  $ui.Form.BackColor = Get-DiagColor '#F1F5F9'
  $ui.Form.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.0)
  $ui.Form.Add_FormClosing({ param($s, $e) $script:DiagClosed = $true })

  # ---------- Header ----------
  $header = New-Object System.Windows.Forms.Panel
  $header.Location = New-Object System.Drawing.Point(0, 0)
  $header.Size = New-Object System.Drawing.Size(820, 96)
  $header.BackColor = Get-DiagColor '#0F172A'
  $ui.Form.Controls.Add($header)

  $accent = New-Object System.Windows.Forms.Panel
  $accent.Location = New-Object System.Drawing.Point(0, 93)
  $accent.Size = New-Object System.Drawing.Size(820, 3)
  $accent.BackColor = Get-DiagColor '#22C55E'
  $ui.Form.Controls.Add($accent)

  $lblTitle = New-Object System.Windows.Forms.Label
  $lblTitle.Text = 'BuilderStudioLab · 내 PC 브릿지 점검·복구'
  $lblTitle.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]16.5, [System.Drawing.FontStyle]::Bold)
  $lblTitle.ForeColor = [System.Drawing.Color]::White
  $lblTitle.BackColor = [System.Drawing.Color]::Transparent
  $lblTitle.AutoSize = $true
  $lblTitle.Location = New-Object System.Drawing.Point(30, 16)
  $header.Controls.Add($lblTitle)

  $lblSub = New-Object System.Windows.Forms.Label
  $lblSub.Text = '브릿지 · 작업 스케줄러 · Tailscale · 연결 상태를 한 번에 확인합니다'
  $lblSub.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]10.5)
  $lblSub.ForeColor = Get-DiagColor '#CBD5E1'
  $lblSub.BackColor = [System.Drawing.Color]::Transparent
  $lblSub.AutoSize = $true
  $lblSub.Location = New-Object System.Drawing.Point(32, 57)
  $header.Controls.Add($lblSub)

  $lblVer = New-Object System.Windows.Forms.Label
  $lblVer.Text = 'Windows 10 / 11 · ' + $BridgeVersion
  $lblVer.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5)
  $lblVer.ForeColor = Get-DiagColor '#94A3B8'
  $lblVer.BackColor = [System.Drawing.Color]::Transparent
  $lblVer.Size = New-Object System.Drawing.Size(200, 20)
  $lblVer.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
  $lblVer.Location = New-Object System.Drawing.Point(590, 57)
  $header.Controls.Add($lblVer)

  # ---------- 4개 점검 카드 ----------
  $titles = @(
    '1) 브릿지 엔진 프로세스',
    '2) 작업 스케줄러 (PicklePCBridge · PicklePCWatchdog)',
    '3) Tailscale 로그인 · Funnel',
    '4) 로컬 · 공개 /ping, /lock 응답'
  )
  $cardTop = 118
  $cardH = 92
  $cardGap = 10
  for ($i = 0; $i -lt 4; $i++) {
    $y = $cardTop + ($i * ($cardH + $cardGap))
    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point(30, $y)
    $card.Size = New-Object System.Drawing.Size(760, $cardH)
    $card.BackColor = [System.Drawing.Color]::White
    $ui.Form.Controls.Add($card)

    $bar = New-Object System.Windows.Forms.Panel
    $bar.Location = New-Object System.Drawing.Point(0, 0)
    $bar.Size = New-Object System.Drawing.Size(5, $cardH)
    $bar.BackColor = Get-DiagColor '#94A3B8'
    $card.Controls.Add($bar)

    $num = New-Object System.Windows.Forms.Label
    $num.Text = [string]$titles[$i]
    $num.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]10.5, [System.Drawing.FontStyle]::Bold)
    $num.ForeColor = Get-DiagColor '#0F172A'
    $num.BackColor = [System.Drawing.Color]::White
    $num.AutoSize = $true
    $num.Location = New-Object System.Drawing.Point(20, 10)
    $card.Controls.Add($num)

    $badge = New-Object System.Windows.Forms.Label
    $badge.Text = '확인 전'
    $badge.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.0, [System.Drawing.FontStyle]::Bold)
    $badge.ForeColor = [System.Drawing.Color]::White
    $badge.BackColor = Get-DiagColor '#94A3B8'
    $badge.Size = New-Object System.Drawing.Size(92, 24)
    $badge.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $badge.Location = New-Object System.Drawing.Point(652, 9)
    $card.Controls.Add($badge)

    $det = New-Object System.Windows.Forms.Label
    $det.Text = '점검 전'
    $det.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]8.5)
    $det.ForeColor = Get-DiagColor '#475569'
    $det.BackColor = [System.Drawing.Color]::White
    $det.AutoSize = $false
    $det.Size = New-Object System.Drawing.Size(708, 48)
    $det.Location = New-Object System.Drawing.Point(20, 38)
    $card.Controls.Add($det)

    $ui.Cards += @{ Panel = $card; Bar = $bar; Title = $num; Badge = $badge; Detail = $det }
  }

  # ---------- 상태 줄 ----------
  $lblStatus = New-Object System.Windows.Forms.Label
  $lblStatus.Text = '점검을 준비하고 있습니다...'
  $lblStatus.Font = New-Object System.Drawing.Font('Malgun Gothic', [float]9.5, [System.Drawing.FontStyle]::Bold)
  $lblStatus.ForeColor = Get-DiagColor '#334155'
  $lblStatus.Size = New-Object System.Drawing.Size(760, 24)
  $lblStatus.Location = New-Object System.Drawing.Point(30, 540)
  $ui.Form.Controls.Add($lblStatus)
  $ui.StatusLabel = $lblStatus

  # ---------- 하단 버튼 ----------
  $btnRecheck = New-DiagButton -Text '🔄 다시 점검' -X 30 -Y 574 -W 182 -H 46 -Back '#2563EB' -Size 10.5
  $btnRepair  = New-DiagButton -Text '🔧 원클릭 복구 실행' -X 222 -Y 574 -W 182 -H 46 -Back '#EA580C' -Size 10.5
  $btnCopy    = New-DiagButton -Text '📋 연결 정보 다시 복사' -X 414 -Y 574 -W 182 -H 46 -Back '#334155' -Size 10.0
  $btnClose   = New-DiagButton -Text '닫기' -X 606 -Y 574 -W 182 -H 46 -Back '#E2E8F0' -Fore '#334155' -Size 10.5
  $ui.Form.Controls.Add($btnRecheck)
  $ui.Form.Controls.Add($btnRepair)
  $ui.Form.Controls.Add($btnCopy)
  $ui.Form.Controls.Add($btnClose)
  Set-DiagButtonEmoji $btnRecheck '10.5'
  Set-DiagButtonEmoji $btnRepair '10.5'
  Set-DiagButtonEmoji $btnCopy '10.0'
  $ui.BtnRecheck = $btnRecheck
  $ui.BtnRepair = $btnRepair
  $ui.BtnCopy = $btnCopy
  $ui.BtnClose = $btnClose

  $btnRecheck.Add_Click({
    if ($script:DiagBusy) { return }
    [void](Update-DiagAll $script:DiagUi)
  })

  $btnRepair.Add_Click({
    if ($script:DiagBusy) { return }
    $ui2 = $script:DiagUi
    try {
      $script:DiagBusy = $true
      Set-DiagBusy $ui2 $true
      $ui2.StatusLabel.Text = '원클릭 복구를 실행하고 있습니다...'
      $ui2.StatusLabel.ForeColor = Get-DiagColor '#EA580C'
      Pump-Diag
      $onStep = {
        param([string]$m)
        if ($script:DiagUi) {
          $script:DiagUi.StatusLabel.Text = ('복구 중 · ' + $m)
          $script:DiagUi.StatusLabel.ForeColor = Get-DiagColor '#EA580C'
          Pump-Diag
        }
      }
      Invoke-DiagRepair -OnStep $onStep
      $script:DiagBusy = $false
      [void](Update-DiagAll $ui2)
    } catch {
      $script:DiagBusy = $false
      try {
        $ui2.StatusLabel.Text = ('복구 중 오류: ' + $_.Exception.Message)
        $ui2.StatusLabel.ForeColor = Get-DiagColor '#DC2626'
      } catch { }
      Set-DiagBusy $ui2 $false
    }
  })

  $btnCopy.Add_Click({
    if ($script:DiagBusy) { return }
    $ui2 = $script:DiagUi
    try {
      $txt = ''
      if (Test-Path $InfoFile) { try { $txt = [string][System.IO.File]::ReadAllText($InfoFile) } catch { } }
      if ([string]::IsNullOrWhiteSpace($txt)) {
        $tk = Get-DiagToken
        $pub = Get-DiagPublicBase
        if ($tk) {
          $lines = @('[Pickle PC Bridge 접속 정보]')
          if ($pub) { $lines += '1) 접속 주소 (URL)'; $lines += $pub } else { $lines += '1) 접속 주소 (URL) — public-url.txt 없음' }
          $lines += '2) 인증 토큰 (Bearer)'
          $lines += $tk
          $lines += '3) 사용 방법: GET /ping · GET /lock · POST /exec  (헤더 Authorization: Bearer <토큰>)'
          $txt = ($lines -join "`r`n")
        }
      }
      if ([string]::IsNullOrWhiteSpace($txt)) {
        $ui2.StatusLabel.Text = '복사할 연결 정보가 없습니다 (AI-연결정보.txt · token.txt 없음)'
        $ui2.StatusLabel.ForeColor = Get-DiagColor '#DC2626'
        Pump-Diag
        return
      }
      if (Copy-DiagText $txt) {
        $ui2.StatusLabel.Text = '연결 정보를 클립보드에 복사했습니다. AI 채팅창에 붙여넣으세요.'
        $ui2.StatusLabel.ForeColor = Get-DiagColor '#16A34A'
      } else {
        $ui2.StatusLabel.Text = '클립보드 복사에 실패했습니다 — AI-연결정보.txt 를 직접 열어 복사하세요'
        $ui2.StatusLabel.ForeColor = Get-DiagColor '#DC2626'
      }
      Pump-Diag
    } catch { }
  })

  $btnClose.Add_Click({
    try { $script:DiagClosed = $true; $script:DiagUi.Form.Close() } catch { }
  })

  return $ui
}

function Show-DiagnoseWindow {
  $ui = New-DiagnoseUi
  $script:DiagUi = $ui
  $script:DiagClosed = $false
  $ui.Form.Show()
  Pump-Diag
  [void](Update-DiagAll $ui)
  while (-not $script:DiagClosed) {
    try { [System.Windows.Forms.Application]::DoEvents() } catch { break }
    Start-Sleep -Milliseconds 40
  }
  try { $ui.Form.Dispose() } catch { }
}

function Invoke-DiagHeadless {
  $results = @(Get-DiagAll -Ui $null)
  $okCount = @($results | Where-Object { $_.Ok }).Count
  foreach ($r in $results) {
    $badge = '오류·주의'
    if ($r.Ok) { $badge = '정상' }
    Write-Output ('[' + $badge + '] ' + $r.Id + ') ' + $r.Title + ' — ' + $r.Detail)
  }
  Write-Output ('요약: 정상 ' + $okCount + '/' + $results.Count)
  if ($okCount -eq $results.Count) { exit 0 } else { exit 1 }
}

# __DIAG_MAIN__
if ($Headless) {
  Invoke-DiagHeadless
} else {
  Show-DiagnoseWindow
}
'@

$RotateKeysTemplate = @'
param(
  [ValidateSet('token','render','all')]
  [string]$Target = 'token',
  [string]$Root = 'C:\pickle-bridge',
  [switch]$NoAcl
)

# ============================================================================
#  BuilderStudioLab · Pickle PC Bridge — 키 교체 도구 (rotate-keys.ps1)
#
#  용도
#   - token.txt (브릿지 Bearer 토큰) 또는 render-key.txt (렌더 전용 키)를
#     CSPRNG(RandomNumberGenerator)로 새로 발급하고 원자적으로 교체합니다.
#   - 화면·로그에는 마스킹된 미리보기(앞 4자 + 길이)만 출력합니다. 원문은 절대 출력·기록하지 않습니다.
#   - 토큰을 바꾸면 같은 폴더의 AI-연결정보.txt 안의 예전 토큰도 새 토큰으로 바뀝니다.
#
#  사용 예
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\pickle-bridge\rotate-keys.ps1 -Target token
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\pickle-bridge\rotate-keys.ps1 -Target render
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\pickle-bridge\rotate-keys.ps1 -Target all
#   (교체 후 브릿지를 재시작해야 새 키가 적용됩니다: C:\pickle-bridge\restart-bridge.ps1 또는 PicklePCBridge 작업 재시작)
#
#  Windows PowerShell 5.1 / PowerShell 7 모두 동작합니다.
# ============================================================================
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

if ([string]::IsNullOrWhiteSpace($Root)) { $Root = 'C:\pickle-bridge' }
$Root = $Root.TrimEnd('\', '/')
$utf8nobom = New-Object System.Text.UTF8Encoding($false)
$utf8bom   = New-Object System.Text.UTF8Encoding($true)

function New-RandomHex {
  param([int]$Bytes = 16)
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try {
    $buf = New-Object byte[] $Bytes
    $rng.GetBytes($buf)
    return (-join ($buf | ForEach-Object { $_.ToString('x2') }))
  } finally {
    try { $rng.Dispose() } catch { }
  }
}

function Get-MaskedPreview {
  param([string]$Secret)
  if ([string]::IsNullOrEmpty($Secret)) { return '(empty)' }
  $n = $Secret.Length
  $show = 4
  if ($n -le $show) { $show = 1 }
  $dots = $n - $show
  if ($dots -lt 0) { $dots = 0 }
  if ($dots -gt 12) { $dots = 12 }
  return ($Secret.Substring(0, $show) + ('*' * $dots) + ' (len=' + $n + ')')
}

function Set-OwnerOnlyAcl {
  param([string]$Path)
  if ($NoAcl) { return $false }
  try {
    $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $sid = $id.User.Value
    $null = & icacls.exe $Path /inheritance:r /grant:r ('*' + $sid + ':(F)') 2>&1
    return ($LASTEXITCODE -eq 0)
  } catch { return $false }
}

function Write-SecretFile {
  param([string]$Path, [string]$Value)
  $dir = Split-Path -Parent $Path
  if ($dir -and (-not (Test-Path $dir))) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $tmp = $Path + '.tmp-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
  [System.IO.File]::WriteAllText($tmp, $Value, $utf8nobom)
  $aclOk = Set-OwnerOnlyAcl $tmp
  try {
    if (Test-Path $Path) {
      try { [System.IO.File]::Replace($tmp, $Path, $null) }
      catch { Copy-Item -Path $tmp -Destination $Path -Force; try { Remove-Item -Path $tmp -Force } catch { } }
    } else {
      Move-Item -Path $tmp -Destination $Path -Force
    }
  } catch {
    try { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue } catch { }
    throw
  }
  $aclOk2 = Set-OwnerOnlyAcl $Path
  return ($aclOk -or $aclOk2)
}

function Rotate-OneFile {
  param([string]$Path, [string]$Label, [int]$Bytes = 16)
  $old = ''
  if (Test-Path $Path) { try { $old = ([string](Get-Content -Path $Path -Raw)).Trim() } catch { $old = '' } }
  $new = New-RandomHex -Bytes $Bytes
  $acl = $false
  try { $acl = Write-SecretFile -Path $Path -Value $new } catch { $acl = $false }
  return @{ Old = $old; New = $new; Path = $Path; Label = $Label; Acl = $acl }
}

function Write-RotateResult {
  param($Result)
  Write-Output ('[OK] ' + [string]$Result.Label + ' rotated · ' + (Get-MaskedPreview ([string]$Result.New)) + ' · owner-only ACL=' + [bool]$Result.Acl)
}

$rootExists = Test-Path $Root
if (-not $rootExists) {
  Write-Output ('[ERROR] 설치 폴더가 없습니다: ' + $Root)
  exit 1
}

if ($Target -eq 'token' -or $Target -eq 'all') {
  $tokenPath = Join-Path $Root 'token.txt'
  $r = Rotate-OneFile -Path $tokenPath -Label 'token.txt'
  Write-RotateResult $r
  # AI-연결정보.txt 안의 예전 토큰을 새 토큰으로 바꿉니다 (원문은 출력하지 않음)
  $infoPath = Join-Path $Root 'AI-연결정보.txt'
  if ($r.Old -and (Test-Path $infoPath)) {
    try {
      $txt = [System.IO.File]::ReadAllText($infoPath, [System.Text.Encoding]::UTF8)
      if ($txt.Contains([string]$r.Old)) {
        $txt = $txt.Replace([string]$r.Old, [string]$r.New)
        $tmpInfo = $infoPath + '.tmp-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
        [System.IO.File]::WriteAllText($tmpInfo, $txt, $utf8bom)
        try {
          if (Test-Path $infoPath) { [System.IO.File]::Replace($tmpInfo, $infoPath, $null) }
          else { Move-Item -Path $tmpInfo -Destination $infoPath -Force }
        } catch {
          Copy-Item -Path $tmpInfo -Destination $infoPath -Force
          try { Remove-Item -Path $tmpInfo -Force } catch { }
        }
        Write-Output '[OK] AI-연결정보.txt 동기화 완료 (새 토큰으로 갱신)'
      } else {
        Write-Output '[INFO] AI-연결정보.txt 안에 예전 토큰이 없어 그대로 두었습니다.'
      }
    } catch {
      Write-Output '[WARN] AI-연결정보.txt 자동 갱신 실패 — [연결 정보 다시 복사]로 새 토큰을 다시 받으세요.'
    }
  }
  Write-Output '[안내] 브릿지를 재시작해야 새 토큰이 적용됩니다: restart-bridge.ps1 (또는 PicklePCBridge 작업 재시작)'
}

$renderPath = Join-Path $Root 'render-key.txt'
$renderExists = Test-Path $renderPath
if ($Target -eq 'render') {
  $rr = Rotate-OneFile -Path $renderPath -Label 'render-key.txt'
  Write-RotateResult $rr
  Write-Output '[안내] 렌더 라우트(v2.3.1+)를 쓰는 브릿지라면 재시작 후 새 render-key가 적용됩니다.'
} elseif ($Target -eq 'all') {
  if ($renderExists) {
    $rr = Rotate-OneFile -Path $renderPath -Label 'render-key.txt'
    Write-RotateResult $rr
    Write-Output '[안내] render-key.txt도 교체했습니다. 렌더 라우트를 쓰는 브릿지는 재시작이 필요합니다.'
  } else {
    Write-Output '[SKIP] render-key.txt 없음 — 렌더 키를 쓰지 않는 설치입니다.'
  }
}

Write-Output '완료: 새 키 원문은 이 화면·로그에 출력되지 않았습니다. AI-연결정보.txt 또는 token.txt 파일에서 직접 확인하세요.'
'@

$BatTemplate = @'
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\pickle-bridge\diagnose-bridge.ps1"
'@

# ============================================================================
#  실행 시작 (여기서부터 실제 설치가 진행됩니다)
# ============================================================================
if ($Headless -or (-not $script:IsWin)) {
  # 헤드리스(CLI) 설치 - GUI 없이 콘솔에서 진행
  try {
    # --- 설치 비밀번호 게이트 (Headless) ---
    #  -Passcode 가 있으면 그대로 검증하고, 없으면 콘솔에서 입력받습니다.
    $code = [string]$Passcode
    if ([string]::IsNullOrEmpty($code)) { $code = Read-PasscodeFromConsole }

    $expected = ''
    $netError = ''
    try { $expected = Get-PasscodeHash } catch { $netError = [string]$_.Exception.Message }
    if ($netError -or [string]::IsNullOrEmpty($expected)) {
      Write-ErrMsg ('설치 비밀번호를 확인하지 못했습니다 (passcode.sha256 다운로드 실패): ' + $netError)
      exit 1
    }
    if (-not (Test-Passcode -Code $code -ExpectedHash $expected)) {
      Write-ErrMsg '설치 비밀번호가 올바르지 않습니다. 다시 확인해 주세요.'
      exit 1
    }
    Write-Ok '설치 비밀번호 확인 완료'

    $r = Invoke-PickleBridgeInstall -Interactive $false
    if ($r -and $r.Ok) { exit 0 } else { exit 1 }
  } catch {
    Write-ErrMsg ([string]$_.Exception.Message)
    Write-Host '위 오류 메시지를 복사해서 AI에게 보여 주세요. 같은 스크립트를 다시 실행해도 안전합니다.' -ForegroundColor Red
    exit 1
  }
} else {
  # GUI 설치 마법사 (기본) — 마법사가 열리면 설치 전에 비밀번호 입력 화면(게이트)을 먼저 표시합니다.
  $form = $null
  try {
    $script:PasscodeOk = $false
    $form = Build-InstallerUi
    $form.Show()
    Pump-Ui

    # 1) 비밀번호 입력 화면: 검증을 통과해야만 설치 화면으로 넘어갑니다.
    while ((-not $script:PasscodeOk) -and (-not $script:UiClosed)) {
      try { [System.Windows.Forms.Application]::DoEvents() } catch { break }
      Start-Sleep -Milliseconds 40
    }

    if ($script:PasscodeOk -and (-not $script:UiClosed)) {
      # 2) 검증 성공 → 즉시 5단계 설치 화면으로 전환되어 자동 설치 시작
      try {
        $script:InstallResult = Invoke-PickleBridgeInstall -Interactive $true
        if ($script:InstallResult -and $script:InstallResult.Ok) {
          Show-CompletionUi -Result $script:InstallResult
        } elseif ($null -ne $script:Ui -and $script:Ui.ActionMode -eq 'busy') {
          Set-ActionButtons -Mode 'failed'
        }
      } catch [System.OperationCanceledException] {
        # 사용자가 설치 창을 닫음 -> 조용히 종료
      } catch {
        $msg = [string]$_.Exception.Message
        Write-ErrMsg $msg
        Set-StatusUi ('설치 중 오류: ' + $msg) '#DC2626'
        Set-StepState $script:CurrentStep 'error' ('오류: ' + $msg)
        Set-ActionButtons -Mode 'failed'
      }
    }

    # 사용자가 창을 닫을 때까지 메시지 루프 유지
    while (-not $script:UiClosed) {
      try { [System.Windows.Forms.Application]::DoEvents() } catch { break }
      Start-Sleep -Milliseconds 40
    }
    try { if ($null -ne $form) { $form.Dispose() } } catch { }
  } catch {
    Write-Host ('[오류] GUI 설치 화면을 시작하지 못했습니다: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host '  콘솔에서 설치하려면 -Headless 옵션으로 다시 실행해 주세요.' -ForegroundColor Yellow
    Write-Host ('  예: powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm ' + $SetupUrl + '))) -Headless"') -ForegroundColor Yellow
    exit 1
  }
}
