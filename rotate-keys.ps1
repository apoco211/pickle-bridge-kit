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
