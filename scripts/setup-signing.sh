#!/usr/bin/env bash
# 맥에서 한 번만 실행: 앱 서명용 자체 서명 인증서를 만들고 GitHub Actions 비밀값으로 등록한다.
#
# 왜 필요한가: macOS는 손쉬운 사용·입력 모니터링 권한을 "앱 서명"에 묶어 둔다.
# 임시(ad-hoc) 서명은 빌드마다 바뀌어서 업데이트할 때마다 권한을 다시 켜야 한다.
# 같은 인증서로 계속 서명하면 업데이트해도 권한이 유지된다.
#
# 인증서는 이 앱 서명에만 쓰이며, 개인 키는 GitHub 비밀값에만 저장되고 이 스크립트가 끝나면 지워진다.
set -euo pipefail

REPO="${REPO:-GooKoMa/mac-key-to-phone}"
NAME="MacKeyToPhone Self-Signed"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

PASSWORD="$(uuidgen)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$NAME" -out "$WORK/cert.p12" -passout "pass:$PASSWORD" \
  -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1
base64 -i "$WORK/cert.p12" | tr -d '\n' > "$WORK/cert.b64"
echo "인증서를 만들었습니다: $NAME (10년 유효)"

if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  gh secret set MAC_CERT_P12 -R "$REPO" < "$WORK/cert.b64"
  gh secret set MAC_CERT_PASSWORD -R "$REPO" --body "$PASSWORD"
  echo "GitHub 비밀값 등록 완료 ($REPO)."
else
  # gh가 없으면 클립보드로 복사해서 웹에서 붙여넣게 한다
  URL="https://github.com/$REPO/settings/secrets/actions/new"
  echo
  echo "GitHub CLI(gh)가 없어서 웹에서 직접 등록합니다. 비밀값 2개를 차례로 만듭니다."
  open "$URL"
  pbcopy < "$WORK/cert.b64"
  echo
  echo "1) Name에 MAC_CERT_P12 를 입력하고, Secret 칸에 붙여넣기(⌘V) → Add secret"
  read -r -p "   다 했으면 Enter… "
  printf '%s' "$PASSWORD" | pbcopy
  open "$URL"
  echo "2) Name에 MAC_CERT_PASSWORD 를 입력하고, Secret 칸에 붙여넣기(⌘V) → Add secret"
  read -r -p "   다 했으면 Enter… "
  printf '' | pbcopy
fi

echo
echo "끝났습니다. 다음 빌드부터 고정 서명이 적용됩니다."
echo "(이번 한 번은 서명이 바뀌므로, 새 버전 설치 후 앱 설정에서 '권한 초기화' → 권한 다시 켜기를 해 주세요.)"
