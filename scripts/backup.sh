#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
# VOYA — 일일 백업
#   Supabase(Postgres + Storage) → 암호화 → 클라우드 저장소 (RCLONE_REMOTE)
#
#   필요 환경변수
#     SUPABASE_DB_URL      Session pooler 문자열 (포트 5432)
#     SUPABASE_URL         https://xxxx.supabase.co
#     SUPABASE_SERVICE_KEY service_role 키  ← Storage 백업에만 사용
#     AGE_PUBLIC_KEY       age1... (공개키. 복호화 불가 — 유출돼도 안전)
#     RCLONE_REMOTE        예: pcloud:VOYA/backup
# ─────────────────────────────────────────────────────────────
set -Eeuo pipefail

STAMP="$(date -u +%Y-%m-%d)"
WORK="$(mktemp -d)"
OUT="$WORK/voya-$STAMP"
mkdir -p "$OUT"
trap 'rm -rf "$WORK"' EXIT

log() { printf '\033[2m%s\033[0m %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { printf '\033[31m실패:\033[0m %s\n' "$*" >&2; exit 1; }

: "${SUPABASE_DB_URL:?SUPABASE_DB_URL 없음}"
: "${AGE_PUBLIC_KEY:?AGE_PUBLIC_KEY 없음}"
# accept a pasted "Public key: age1…" line, extra spaces or line breaks: keep only the age1… key itself
AGE_KEY=$(printf '%s' "$AGE_PUBLIC_KEY" | grep -o 'age1[0-9a-z]\{50,\}' | head -1)
if [ -z "$AGE_KEY" ]; then
  if printf '%s' "$AGE_PUBLIC_KEY" | grep -q 'AGE-SECRET-KEY'; then echo "AGE_PUBLIC_KEY 에 개인키(AGE-SECRET-KEY)가 들어가 있어요. 공개키(age1…)로 바꾸고, 개인키는 새로 만드세요." >&2
  else echo "AGE_PUBLIC_KEY 에서 age1… 공개키를 찾지 못했어요" >&2; fi
  exit 1
fi
: "${RCLONE_REMOTE:?RCLONE_REMOTE 없음}"

# ── 1. DB — 역할 / 스키마 / 데이터를 나눠 받는다 ──────────────
#    나눠야 복구할 때 "스키마는 그대로 두고 데이터만" 같은 선택이 가능하다.
log "roles 덤프"
supabase db dump --db-url "$SUPABASE_DB_URL" --role-only -f "$OUT/01-roles.sql"
log "schema 덤프"
supabase db dump --db-url "$SUPABASE_DB_URL"             -f "$OUT/02-schema.sql"
log "data 덤프"
supabase db dump --db-url "$SUPABASE_DB_URL" --data-only --use-copy -f "$OUT/03-data.sql"

for f in 01-roles 02-schema 03-data; do
  [ -s "$OUT/$f.sql" ] || die "$f.sql 이 비어 있음 — 덤프가 실패했다"
done

# ── 2. 매니페스트 — 복구 검증의 기준값 ───────────────────────
#    복원 후 이 숫자와 대조한다. 이게 없으면 "복구됐다"를 증명할 수 없다.
log "테이블별 건수 기록"
psql "$SUPABASE_DB_URL" -At -F, -o "$OUT/manifest.csv" <<'SQL'
SELECT 'table,' || relname || ',' || n_live_tup
FROM pg_stat_user_tables WHERE schemaname='public' ORDER BY relname;
SQL
{
  echo "generated_at,$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "source,${SUPABASE_URL:-unknown}"
} >> "$OUT/manifest.csv"

# ── 3. Storage — 영수증·표지 사진. DB 덤프에 안 들어간다 ──────────
if [ -n "${SUPABASE_URL:-}" ] && [ -n "${SUPABASE_SERVICE_KEY:-}" ]; then
  log "Storage 백업"
  mkdir -p "$OUT/storage"
  BUCKETS=$(curl -fsS "$SUPABASE_URL/storage/v1/bucket" \
    -H "Authorization: Bearer $SUPABASE_SERVICE_KEY" \
    -H "apikey: $SUPABASE_SERVICE_KEY" | jq -r '.[].name' || true)
  # 폴더 안까지 내려간다. 목록 API 는 한 단계씩만 보여주므로(폴더는 id 가 null) 폴더를 만나면 그 안을 다시 훑는다.
  storage_list() {   # storage_list <bucket> <prefix>
    curl -fsS -X POST "$SUPABASE_URL/storage/v1/object/list/$1" \
      -H "Authorization: Bearer $SUPABASE_SERVICE_KEY" \
      -H "apikey: $SUPABASE_SERVICE_KEY" -H "Content-Type: application/json" \
      -d "$(jq -nc --arg p "$2" '{prefix:$p,limit:1000,sortBy:{column:"name",order:"asc"}}')"
  }
  storage_fetch() {  # storage_fetch <bucket> <prefix — 비어 있거나 "a/b/" 꼴>
    local B="$1" P="$2" ITEMS KIND NAME ENC
    ITEMS=$(storage_list "$B" "$P") || die "Storage 목록을 못 받았다: $B/$P"
    # 한 줄 = 종류(D 폴더 / F 파일) <탭> 이름 <탭> 주소용으로 인코딩한 이름
    while IFS=$'\t' read -r KIND NAME ENC; do
      [ -n "$NAME" ] || continue
      if [ "$KIND" = "D" ]; then
        storage_fetch "$B" "${P}${NAME}/"
      else
        mkdir -p "$OUT/storage/$B/$P"
        curl -fsS "$SUPABASE_URL/storage/v1/object/$B/${P}${ENC}" \
          -H "Authorization: Bearer $SUPABASE_SERVICE_KEY" \
          -H "apikey: $SUPABASE_SERVICE_KEY" \
          -o "$OUT/storage/$B/${P}${NAME}" \
          || die "Storage 파일을 못 받았다: $B/${P}${NAME}"
        log "  $B/${P}${NAME}"
      fi
    done < <(printf '%s' "$ITEMS" | jq -r '.[] | [(if .id == null then "D" else "F" end), .name, (.name | @uri)] | @tsv')
  }
  for B in $BUCKETS; do
    mkdir -p "$OUT/storage/$B"
    storage_fetch "$B" ""
  done
  # 몇 개를 담았는지 남긴다 — 복구 훈련 때 「있어야 할 문서 수」와 맞춰볼 근거
  echo "storage_files,$(find "$OUT/storage" -type f | wc -l | tr -d ' ')" >> "$OUT/manifest.csv"
else
  log "Storage 건너뜀 (SUPABASE_URL / SERVICE_KEY 미설정)"
fi

# ── 3b. 앱 코드 (git 전체 이력) ──────────────────────────────
#    GitHub 저장소가 사라져도 이 파일 하나로 되살린다: git clone voya.bundle voya
if git -C "${GITHUB_WORKSPACE:-.}" rev-parse --git-dir >/dev/null 2>&1; then
  log "코드 백업 (git bundle)"
  git -C "${GITHUB_WORKSPACE:-.}" bundle create "$OUT/code-voya.bundle" --all >/dev/null 2>&1 \
    && echo "code_commit,$(git -C "${GITHUB_WORKSPACE:-.}" rev-parse --short HEAD)" >> "$OUT/manifest.csv" \
    || log "  코드 번들 실패 — 계속 진행"
fi

# ── 4. 압축 → 암호화 ────────────────────────────────────────
#    age 공개키 암호화. CI에는 공개키만 둔다 = CI가 털려도 과거 백업은 못 연다.
log "압축·암호화"
TAR="$WORK/voya-$STAMP.tar.gz"
tar -czf "$TAR" -C "$WORK" "voya-$STAMP"
age -r "$AGE_KEY" -o "$TAR.age" "$TAR"
rm -f "$TAR"
SIZE=$(du -h "$TAR.age" | cut -f1)

# ── 5. 업로드 ───────────────────────────────────────────────
log "업로드 ${RCLONE_REMOTE%%:*} ($SIZE)"
rclone copy "$TAR.age" "$RCLONE_REMOTE/daily/" --checksum --no-traverse
# 매월 1일은 월말본으로 따로 보관 (1년 보관)
if [ "$(date -u +%d)" = "01" ]; then
  rclone copy "$TAR.age" "$RCLONE_REMOTE/monthly/" --checksum --no-traverse
fi

# ── 6. 보관 주기 정리 ───────────────────────────────────────
#    일일 30일 / 월말본 400일
log "오래된 백업 정리"
rclone delete "$RCLONE_REMOTE/daily/"   --min-age 30d  || true
rclone delete "$RCLONE_REMOTE/monthly/" --min-age 400d || true

# ── 7. 업로드 검증 ──────────────────────────────────────────
rclone lsf "$RCLONE_REMOTE/daily/voya-$STAMP.tar.gz.age" >/dev/null \
  || die "업로드된 파일을 다시 찾지 못했다"

log "완료 — voya-$STAMP.tar.gz.age ($SIZE)"
