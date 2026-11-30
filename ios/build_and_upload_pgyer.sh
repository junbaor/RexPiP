#!/usr/bin/env bash
# [INPUT]: depends on ios/project.yml, root .env.local/.env (REXPIP_TEAM_ID, REXPIP_BUNDLE_ID, REXPIP_DEFAULT_SERVER_URL, PGYER_API_KEY), xcodegen, xcodebuild, and local signing assets
# [OUTPUT]: builds signed Release arm64 RexPiP.ipa and uploads it to Pgyer via COS API v2
# [POS]: One-shot iOS build, signing, verification, and Pgyer release script in ios/
# [PROTOCOL]: Update this header on change, then check AGENTS.md

set -euo pipefail

IOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$IOS_DIR/.." && pwd)"
cd "$IOS_DIR"

load_dotenv_file() {
  local env_file="$1"
  [ -f "$env_file" ] || return 0
  while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    local line="${raw_line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*$ ]] && continue
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      local key="${BASH_REMATCH[2]}"
      local val="${BASH_REMATCH[3]}"
      val="${val#"${val%%[![:space:]]*}"}"
      val="${val%"${val##*[![:space:]]}"}"
      if [[ "$val" =~ ^\"(.*)\"$ ]]; then
        val="${BASH_REMATCH[1]}"
      elif [[ "$val" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
      fi
      if [ -z "${!key+x}" ] || [ -z "${!key}" ]; then
        export "${key}=${val}"
      fi
    fi
  done < "$env_file"
}

load_dotenv_file "$ROOT_DIR/.env.local"
load_dotenv_file "$ROOT_DIR/.env"

TEAM_ID="${REXPIP_TEAM_ID:-}"
BUNDLE_ID="${REXPIP_BUNDLE_ID:-com.junbaor.rexpip}"
DEFAULT_SERVER_URL="${REXPIP_DEFAULT_SERVER_URL:-http://127.0.0.1:8787}"
BUILD_NUM="${REXPIP_BUILD_NUM:-$(date +%Y%m%d%H%M)}"
UPDATE_DESC="${1:-RexPiP Release Build ${BUILD_NUM}}"
WORK_DIR="$IOS_DIR/.build/release_${BUILD_NUM}"
ARCHIVE_PATH="$WORK_DIR/RexPiP.xcarchive"
EXPORT_DIR="$WORK_DIR/export"

if [ -z "$TEAM_ID" ]; then
  echo "ERROR: 请在环境变量或项目根目录 .env.local 中设置 REXPIP_TEAM_ID" >&2
  exit 1
fi

if [ -z "${PGYER_API_KEY:-}" ]; then
  echo "ERROR: 请在环境变量或项目根目录 .env.local 中设置 PGYER_API_KEY" >&2
  exit 1
fi

mkdir -p "$WORK_DIR" "$EXPORT_DIR"

echo "=== [1/5] XcodeGen 生成 RexPiP.xcodeproj ==="
xcodegen generate --spec "$IOS_DIR/project.yml"

echo "=== [2/5] 编译 Release arm64 Archive ==="
xcodebuild \
  -project "$IOS_DIR/RexPiP.xcodeproj" \
  -scheme RexPiP \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE_PATH" \
  -derivedDataPath "$IOS_DIR/.build/DerivedData" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  REXPIP_DEFAULT_SERVER_URL="$DEFAULT_SERVER_URL" \
  CURRENT_PROJECT_VERSION="$BUILD_NUM" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" \
  archive | tail -n 30

APP_SRC="$ARCHIVE_PATH/Products/Applications/RexPiP.app"
if [ ! -d "$APP_SRC" ]; then
  echo "ERROR: Archive 未产出 RexPiP.app" >&2
  exit 1
fi

echo "=== [3/5] 签名与打包 IPA（优先尝试 Ad Hoc，失败自动回退 Wildcard Development） ==="
IPA_PATH=""
SIGN_MODE=""

cat > "$WORK_DIR/ExportOptionsAdHoc.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>release-testing</string>
	<key>teamID</key>
	<string>${TEAM_ID}</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>stripSwiftSymbols</key>
	<true/>
	<key>compileBitcode</key>
	<false/>
</dict>
</plist>
EOF

if xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$WORK_DIR/ExportOptionsAdHoc.plist" \
  -allowProvisioningUpdates > "$WORK_DIR/export_adhoc.log" 2>&1; then
  if [ -f "$EXPORT_DIR/RexPiP.ipa" ]; then
    IPA_PATH="$EXPORT_DIR/RexPiP.ipa"
    SIGN_MODE="AdHoc (Apple Distribution)"
    echo "Ad Hoc 自动导出成功: $IPA_PATH"
  fi
else
  echo "Ad Hoc 自动导出未完成（详情见 $WORK_DIR/export_adhoc.log），切换到本机 Wildcard Profile 签名..."
fi

if [ -z "$IPA_PATH" ]; then
  WILDCARD_PROFILE="$(python3 - "$TEAM_ID" <<'PY'
import glob, os, plistlib, subprocess, sys
from datetime import datetime, timezone
team = sys.argv[1]
best = None
for p in glob.glob(os.path.expanduser('~/Library/Developer/Xcode/UserData/Provisioning Profiles/*.mobileprovision')):
    try:
        xml = subprocess.check_output(['security', 'cms', '-D', '-i', p], stderr=subprocess.DEVNULL)
        d = plistlib.loads(xml)
        aid = d.get('Entitlements', {}).get('application-identifier', '')
        exp = d.get('ExpirationDate')
        if d.get('TeamIdentifier', [''])[0] == team and aid == f'{team}.*' and len(d.get('ProvisionedDevices', [])) > 0:
            if exp and exp.replace(tzinfo=timezone.utc) > datetime.now(timezone.utc):
                best = (exp, p)
    except Exception:
        pass
if best:
    print(best[1])
PY
)"
  if [ -z "$WILDCARD_PROFILE" ]; then
    echo "ERROR: 未找到可用的 ${TEAM_ID}.* Wildcard Provisioning Profile" >&2
    exit 1
  fi

  DEV_CERT="$(python3 - "$WILDCARD_PROFILE" <<'PY'
import plistlib, subprocess, sys
p = sys.argv[1]
d = plistlib.loads(subprocess.check_output(['security', 'cms', '-D', '-i', p], stderr=subprocess.DEVNULL))
local_out = subprocess.check_output(['security', 'find-identity', '-v', '-p', 'codesigning']).decode()
for c in d.get('DeveloperCertificates', []):
    fp = subprocess.check_output(['openssl', 'x509', '-inform', 'DER', '-noout', '-fingerprint', '-sha1'], input=c).decode()
    sha1 = fp.split('=')[-1].strip().replace(':', '')
    if sha1 in local_out:
        print(sha1)
        break
PY
)"
  if [ -z "$DEV_CERT" ]; then
    echo "ERROR: 本机钥匙串未找到与 Wildcard Profile 匹配的签名证书" >&2
    exit 1
  fi

  PAYLOAD_DIR="$WORK_DIR/Payload"
  APP_DST="$PAYLOAD_DIR/RexPiP.app"
  rm -rf "$PAYLOAD_DIR"
  mkdir -p "$PAYLOAD_DIR"
  cp -R "$APP_SRC" "$APP_DST"

  plutil -replace CFBundleVersion -string "$BUILD_NUM" "$APP_DST/Info.plist"
  cp "$WILDCARD_PROFILE" "$APP_DST/embedded.mobileprovision"

  cat > "$WORK_DIR/entitlements.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>application-identifier</key>
	<string>${TEAM_ID}.${BUNDLE_ID}</string>
	<key>com.apple.developer.team-identifier</key>
	<string>${TEAM_ID}</string>
	<key>get-task-allow</key>
	<true/>
	<key>keychain-access-groups</key>
	<array>
		<string>${TEAM_ID}.${BUNDLE_ID}</string>
	</array>
</dict>
</plist>
EOF

  codesign --force --sign "$DEV_CERT" \
    --entitlements "$WORK_DIR/entitlements.plist" \
    --generate-entitlement-der \
    --timestamp=none \
    "$APP_DST"

  codesign --verify --deep --strict --verbose=2 "$APP_DST"

  SHORT_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DST/Info.plist" 2>/dev/null || echo '0.3.0')"
  IPA_PATH="$WORK_DIR/RexPiP_${SHORT_VER}_${BUILD_NUM}.ipa"
  (cd "$WORK_DIR" && zip -qry "$IPA_PATH" Payload)
  SIGN_MODE="Development Wildcard (${TEAM_ID}.*)"
  echo "Wildcard IPA 签名打包成功: $IPA_PATH"
fi

IPA_NAME="$(basename "$IPA_PATH")"
IPA_SIZE="$(du -h "$IPA_PATH" | awk '{print $1}')"
echo "=== [4/5] IPA 校验完成: $IPA_NAME ($IPA_SIZE) | $SIGN_MODE ==="

echo "=== [5/5] 上传 IPA 到蒲公英 (COS API v2) ==="
TOKEN_JSON="$(curl -sS -X POST "https://api.pgyer.com/apiv2/app/getCOSToken" \
  -F "_api_key=${PGYER_API_KEY}" \
  -F "buildType=ios" \
  -F "buildUpdateDescription=${UPDATE_DESC}")"
echo "$TOKEN_JSON" > "$WORK_DIR/pgyer_token.json"

COS_PARSED="$(python3 - "$WORK_DIR/pgyer_token.json" <<'PY'
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    resp = json.load(f)
if resp.get('code') != 0:
    sys.stderr.write(f"ERROR: getCOSToken failed: {resp}\n")
    sys.exit(1)
d = resp['data']
p = d['params']
print("\t".join([d['endpoint'], p['key'], p['signature'], p['x-cos-security-token'], d['key']]))
PY
)"
IFS=$'\t' read -r ENDPOINT COS_KEY COS_SIG COS_TOK BUILD_KEY <<< "$COS_PARSED"

HTTP_CODE="$(curl -sS -o "$WORK_DIR/pgyer_cos.txt" -w "%{http_code}" "$ENDPOINT" \
  --form-string "key=${COS_KEY}" \
  --form-string "signature=${COS_SIG}" \
  --form-string "x-cos-security-token=${COS_TOK}" \
  --form-string "x-cos-meta-file-name=${IPA_NAME}" \
  -F "file=@${IPA_PATH}")"

echo "COS_HTTP_CODE=$HTTP_CODE"
if [ "$HTTP_CODE" != "204" ] && [ "$HTTP_CODE" != "200" ]; then
  cat "$WORK_DIR/pgyer_cos.txt" >&2 || true
  exit 1
fi

for i in $(seq 1 45); do
  sleep 2
  POLL="$(curl -sS "https://api.pgyer.com/apiv2/app/buildInfo?_api_key=${PGYER_API_KEY}&buildKey=${BUILD_KEY}")"
  echo "$POLL" > "$WORK_DIR/pgyer_build_info.json"
  CODE="$(python3 - "$WORK_DIR/pgyer_build_info.json" <<'PY'
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    print(json.load(f).get('code', -1))
PY
)"
  echo "Poll #$i: code=$CODE"
  if [ "$CODE" = "0" ]; then
    python3 - "$WORK_DIR/pgyer_build_info.json" "$IPA_PATH" "$IPA_SIZE" "$SIGN_MODE" <<'PY'
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f).get('data') or {}
shortcut = d.get('buildShortcutUrl') or ''
print("============================================================")
print(" 蒲公英发布成功!")
print(f" 应用名称 : {d.get('buildName')}")
print(f" BundleID : {d.get('buildIdentifier')}")
print(f" 版本号   : v{d.get('buildVersion')} (Build {d.get('buildVersionNo')}, 蒲公英 #{d.get('buildBuildVersion')})")
print(f" 签名模式 : {sys.argv[4]}")
print(f" 安装链接 : https://www.pgyer.com/{shortcut}")
print(f" 二维码   : {d.get('buildQRCodeURL')}")
print(f" 本地 IPA : {sys.argv[2]} ({sys.argv[3]})")
print("============================================================")
PY
    exit 0
  elif [ "$CODE" != "1246" ] && [ "$CODE" != "1247" ]; then
    echo "PGYER_ERROR=$POLL" >&2
    exit 1
  fi
done

echo "ERROR: 等待蒲公英解析超时" >&2
exit 1
