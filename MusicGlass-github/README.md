# MusicGlass

유튜브 음원으로 듣는 개인용 음악 앱 (맥 + 아이폰). 친구들끼리 테스트용이에요.
**개인적인 용도로만 써 주세요.** 유튜브 영상·음원 다운로드는 유튜브 이용약관상 허용되지 않아요.

## 무엇을 하나요
- 스포티파이 보관함을 가져와 유튜브 음원으로 재생, 뮤직비디오 모드, 실시간 가사·번역
- 유튜브 탭: 내 계정 추천·시청 기록·좋아요·재생목록, 쇼츠, 작은 창(PiP), 앰비언트 모드
- 노래·영상 다운로드 (인터넷 없이 재생)
- 맥: 터치바 가사·미니 플레이어

## 맥에 설치
1. [Releases](../../releases)에서 `MusicGlass-mac.zip` 받기 → 압축 풀고 **응용 프로그램** 폴더로 옮기기
   (Apple Silicon 맥 · macOS 26 이상)
2. 처음 열 때 "확인되지 않은 개발자" 경고가 나오면
   **시스템 설정 › 개인정보 보호 및 보안 › 맨 아래 "그래도 열기"**
   또는 터미널에서:
   ```bash
   xattr -dr com.apple.quarantine /Applications/MusicGlass.app
   ```
3. 필요한 프로그램 설치 ([Homebrew](https://brew.sh) 필요):
   ```bash
   brew install yt-dlp ffmpeg deno
   ```

### 내 유튜브 계정 연결 (맥)
평소 쓰는 브라우저(Chrome, Safari, 웨일, Edge, Brave, Firefox 등)에서 youtube.com 에 로그인해 두고,
앱의 YouTube 화면에서 그 브라우저를 고르면 끝이에요.
- 앱은 **그 브라우저의 유튜브·구글 로그인 쿠키를 이 맥 안에서만** 읽어요. 어디로도 보내지 않아요.
- 크롬 계열은 처음에 키체인 창이 뜨면 **항상 허용**.
- Safari 는 **시스템 설정 › 개인정보 보호 및 보안 › 전체 디스크 접근 권한**에서 MusicGlass 를 켜야 해요.

### 스포티파이 연결 (선택)
앱의 Spotify 화면 안내대로 [스포티파이 개발자 대시보드](https://developer.spotify.com/dashboard)에서
앱을 하나 만들고 Client ID 를 붙여 넣으면 돼요. (스포티파이 정책상 Premium 계정 필요)

## 아이폰에 설치
`MusicGlass-iOS.ipa`는 서명이 안 된 파일이라, 각자 자기 애플 계정으로 서명해서 깔아야 해요.
1. 컴퓨터에 [Sideloadly](https://sideloadly.io) 설치 (윈도우·맥 둘 다 돼요)
2. 아이폰을 케이블로 연결 → Sideloadly 에 ipa 끌어다 놓기 → 내 Apple ID 입력 → Start
3. 아이폰 **설정 › 개인정보 보호 및 보안 › 개발자 모드** 켜기 (재시동)
4. **설정 › 일반 › VPN 및 기기 관리**에서 내 Apple ID 앱을 **신뢰**
5. 무료 Apple ID 는 **7일마다** 같은 방법으로 다시 설치해야 해요 (데이터는 유지돼요)

## 버그 제보 · 의견
[Issues](../../issues) › **New issue** › "버그 제보" 또는 "의견 · 기능 요청"을 골라 써 주세요.
스크린샷이 있으면 정말 큰 도움이 돼요.

## 직접 빌드 (개발자용)
```bash
./build.sh                 # 맥 앱 → ./MusicGlass.app
cd iOS && xcodegen generate && open MusicGlassIOS.xcodeproj   # 아이폰 (Signing 에서 내 Team 선택)
./scripts/release.sh       # 친구 배포 파일 → release/
```
