# 내 PC 원격 AI 브릿지 설치 (Windows 10 / 11)

**빌더스튜디오랩** · 받아서 더블클릭하면 3분 안에 설치가 끝납니다.

## 간편 설치 (추천)

1. [`Pickle-Bridge-Install.bat`](./Pickle-Bridge-Install.bat) 다운로드 후 **더블클릭**
2. Windows 경고(SmartScreen)가 뜨면 **[추가 정보] → [실행]**
3. 안내받은 **설치 비밀번호** 입력 → **Tailscale 로그인** → 완료 화면에서 **[AI에게 보낼 연결 정보 복사]** 눌러 AI 채팅창에 붙여넣기

## PowerShell 한 줄 설치 (대안)

```powershell
irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1 | iex
```

상세 설명·문제 해결·완전 제거 방법은 [상세 매뉴얼](docs/GUIDE.md)을 참고하세요.
