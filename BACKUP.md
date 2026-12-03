# 백업 켜기 — 한 번만 하면 되는 절차

VOYA 저장소에는 OOAK와 같은 두 워크플로가 들어 있습니다.

- **일일 백업** (`.github/workflows/backup.yml`) — 매일 03:35 KST. Supabase DB(역할·스키마·데이터)와 Storage를 받아 age 공개키로 암호화한 뒤 Google 드라이브 `VOYA/backup/daily`에 올립니다. 30일 보관, 매월 1일본은 `monthly`에 400일 보관.
- **프로젝트 정지 방지** (`.github/workflows/keepalive.yml`) — 월·목 11:10 KST에 DB에 쿼리 하나를 보내 무료 플랜의 7일 무활동 정지를 막습니다.

시크릿이 없으면 두 작업 모두 실패합니다. 아래 값을 GitHub → CoolMelons/voya → Settings → Secrets and variables → Actions → **New repository secret** 에 넣으세요.

| 이름 | 값 | 어디서 |
|---|---|---|
| `SUPABASE_DB_URL` | Session pooler 연결 문자열 (포트 5432, 비밀번호 포함) | Supabase → voya → Connect → Session pooler. 비밀번호를 모르면 Database → Settings → Reset database password |
| `SUPABASE_URL` | `https://qjlvhotssnttohjmrqme.supabase.co` | |
| `SUPABASE_SERVICE_KEY` | secret 키 (`sb_secret_...`) | Settings → API Keys → Secret keys. Storage 백업에만 씀 |
| `AGE_PUBLIC_KEY` | `age1...` | OOAK 때 만든 공개키를 그대로 써도 됩니다 (개인키 파일로 둘 다 복호화) |
| `GDRIVE_TOKEN` | rclone 토큰 JSON | OOAK 것을 그대로 써도 됩니다. drive.file 범위라 VOYA 폴더도 만들 수 있습니다 |

넣은 뒤 Actions 탭에서 두 워크플로를 각각 **Run workflow** 로 한 번 돌려 초록불을 확인하세요.

복구: 받은 `voya-YYYY-MM-DD.tar.gz.age` 를 `age -d -i <개인키 파일>` 로 풀고, `01-roles.sql` → `02-schema.sql` → `03-data.sql` 순서로 `psql` 에 넣습니다. `manifest.csv` 의 테이블별 건수와 대조하세요.
