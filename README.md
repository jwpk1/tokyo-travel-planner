# TOKYO NOTE · 4인 공동 도쿄 여행 계획

GitHub Pages에서 실행되는 HTML 앱입니다. 이용자는 ChatGPT 계정이 필요 없습니다.

## 기능
- 이메일 로그인 링크/코드 인증, 서버의 비공개 허용 목록에 등록된 4명만 조회·편집
- 1~30일 일정, 날짜별 시간순 지도 마커와 직선 동선
- 구간별 Google Maps 대중교통·도보·자동차 길찾기
- 장소 검색 / 지도 클릭 / 위도·경도로 위치 지정
- 공동 저장과 8초 간격 변경 확인, 동시 수정 충돌 감지
- 엔화 예산, 수동 환율 환산, 준비물, 메모, JSON 백업, 인쇄

## 현재 설정 상태
Supabase 무료 프로젝트에 DB·RLS·가입 제한 훅·사이트 주소 설정을 적용했습니다. **사용 전 관리자가 custom SMTP를 연결해야 인증 메일이 전송됩니다.** 메일 수신부터 로그인까지의 실제 사용자 테스트는 SMTP 연결 뒤 진행해야 합니다.

## 무료 Gmail SMTP 설정
개인 Gmail의 2단계 인증을 켜고 Google 계정에서 앱 비밀번호를 만듭니다. 계정에서 앱 비밀번호를 지원해야 합니다. 학교 계정은 관리자가 제한할 수 있으므로 개인 계정을 발송용으로 사용할 수 있습니다.

Supabase → Authentication → Emails → SMTP Settings → Enable custom SMTP:

| 필드 | 값 |
|---|---|
| Sender email | 발송용 Gmail 전체 주소 |
| Sender name | TOKYO NOTE |
| Host | smtp.gmail.com |
| Port | 587 |
| Username | 같은 Gmail 전체 주소 |
| Password | Google 앱 비밀번호(일반 로그인 비밀번호 아님) |

비밀번호는 Supabase 설정 화면에만 입력하고 GitHub·HTML·채팅에 넣지 마세요. 발송 계정 주소가 인증 메일의 발신자로 표시됩니다. SMTP 저장 후 허용된 학교 이메일로 사이트에서 로그인 링크를 요청합니다. 기본 템플릿의 링크로 로그인 가능하며 코드 템플릿을 쓸 경우 `{{ .Token }}`을 포함해야 합니다. 비용 발생 서비스는 설정하지 않았습니다. Gmail 및 Supabase 발송 제한이 적용됩니다.

공식 안내: [Google 앱 비밀번호](https://support.google.com/mail/answer/185833?hl=ko), [Gmail SMTP](https://support.google.com/mail/answer/7104828?hl=ko), [Supabase SMTP](https://supabase.com/docs/guides/auth/auth-smtp).

## 저장과 접근 제어
`config.js`는 공개 가능한 publishable key만 포함합니다. 실제 이메일 허용 목록은 `trip_private.allowed_emails`에만 보관하며 공개 저장소에 넣지 않습니다. 비회원과 인증되지 않은 이메일은 조회·수정할 수 없습니다. Supabase 관리자는 서버 관리 권한을 가집니다.

`supabase/schema.sql`은 스키마 재현용이며 실제 허용 목록은 포함하지 않습니다. RLS와 저장 RPC는 Supabase Auth의 인증 완료 이메일을 확인합니다. 저장 시 revision 비교로 다른 사람의 변경을 조용히 덮어쓰지 않습니다. 충돌 시 백업 후 최신 계획을 불러와 변경 내용을 다시 반영합니다. 백업은 다운로드한 기기에 개인정보가 남으므로 필요한 사람에게만 공유하세요.

`offline.html`은 기존 기기 내 저장 버전을 보존합니다. 기존 계획이 있으면 이 화면에서 백업하고 공동 버전에 가져옵니다. 자동 이전하지 않습니다.

## 지도
점선은 방문 순서의 직선 연결이며 실제 도로 경로가 아닙니다. 실제 이동 경로는 구간별 길찾기에서 확인합니다. OpenStreetMap 타일, Photon 장소 검색, Google Maps 길찾기 및 jsDelivr 라이브러리를 사용합니다. 해당 서비스에 지도 요청·검색어·길찾기 장소가 전달되며 외부 서비스 장애 시 지도/검색이 제한될 수 있습니다.

## 검증
JavaScript 구문 검사, 인증된 허용 사용자 저장, 비허용/미인증 사용자 차단, RLS 조회 제한, 직접 쓰기/허용 목록 읽기 차단, 잘못된 입력 거부, 동시 revision 충돌 거부, 가입 제한 훅을 검증했습니다. 테스트 데이터는 트랜잭션을 롤백해 남기지 않았습니다. 실제 이메일 로그인과 다중 브라우저 편집은 SMTP 연결 후 검증해야 합니다.
