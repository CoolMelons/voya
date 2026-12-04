# 백업 켜기 — 한 번만 하면 되는 절차

VOYA 저장소에는 OOAK와 같은 두 워크플로가 들어 있습니다.

- **일일 백업** (`.github/workflows/backup.yml`) — 매일 03:35 KST. Supabase DB(역할·스키마·데이터)와 Storage, 그리고 **앱 코드 전체 이력(git bundle)**을 받아 age 공개키로 암호화한 뒤 pCloud `VOYA/backup/daily`에 올립니다. 30일 보관, 매월 1일본은 `monthly`에 400일 보관.
- **프로젝트 정지 방지** (`.github/workflows/keepalive.yml`) — 월·목 11:10 KST에 DB에 쿼리 하나를 보내 무료 플랜의 7일 무활동 정지를 막습니다.

시크릿이 없으면 두 작업 모두 실패합니다. 아래 값을 GitHub → CoolMelons/voya → Settings → Secrets and variables → Actions → **New repository secret** 에 넣으세요.

| 이름 | 값 | 어디서 |
|---|---|---|
| `SUPABASE_DB_URL` | Session pooler 연결 문자열 (포트 5432, 비밀번호 포함) | Supabase → voya → Connect → Session pooler. 비밀번호를 모르면 Database → Settings → Reset database password |
| `SUPABASE_URL` | `https://qjlvhotssnttohjmrqme.supabase.co` | |
| `SUPABASE_SERVICE_KEY` | secret 키 (`sb_secret_...`) | Settings → API Keys → Secret keys. Storage 백업에만 씀 |
| `AGE_PUBLIC_KEY` | `age1...` | OOAK 때 만든 공개키를 그대로 써도 됩니다 (개인키 파일로 둘 다 복호화) |
| `PCLOUD_TOKEN` | rclone pCloud 토큰 JSON | 내 컴퓨터에서 `rclone authorize "pcloud"` 실행 → 브라우저에서 pCloud 로그인 → 터미널에 나온 `{"access_token":...}` 한 줄 전체 |

넣은 뒤 Actions 탭에서 두 워크플로를 각각 **Run workflow** 로 한 번 돌려 초록불을 확인하세요.

복구: 받은 `voya-YYYY-MM-DD.tar.gz.age` 를 `age -d -i <개인키 파일>` 로 풀고, `01-roles.sql` → `02-schema.sql` → `03-data.sql` 순서로 `psql` 에 넣습니다. `manifest.csv` 의 테이블별 건수와 대조하세요.

## pCloud 서버 지역

pCloud 계정이 유럽(EU) 데이터 지역이면 저장소 Settings → Secrets and variables → Actions → **Variables** 탭에 `PCLOUD_HOSTNAME` = `eapi.pcloud.com` 을 추가하세요. 미국 지역이면 아무것도 안 해도 됩니다.

## 코드 복구

백업 파일을 풀면 `code-voya.bundle`이 들어 있어요. `git clone code-voya.bundle voya` 로 저장소 전체(모든 커밋)가 되살아납니다. Supabase 함수 코드(`supabase/functions/ai`)와 SQL(`supabase/*.sql`)도 이 안에 있어요.
