#!/usr/bin/env bash
# 用 SDK 自带的 OpenHarmony 调试签名材料给 HAP 签名。
#
# 背景：SDK 里 OpenHarmony.p12 的 "application release" 证书是**自签**的，与
# UnsgnedDebugProfileTemplate.json 内嵌的证书对不上，直接拼链会报
# "verify certificate chain failed"。因此这里现签一套：
#   用 p12 里的 "openharmony application ca" 私钥签发应用证书 → 链到 OpenHarmony Root CA
#   → 把这张证书写进 profile → 用 profile release 私钥签 profile → 签 HAP。
#
# 用法： scripts/sign_hap.sh <unsigned.hap> <signed.hap> [udid ...]
# 说明：debug profile 会写死允许安装的设备 UDID，换设备必须重签。
set -euo pipefail

IN="${1:?用法: sign_hap.sh <unsigned.hap> <signed.hap> [udid ...]}"
OUT="${2:?缺少输出路径}"
shift 2
UDIDS=("$@")

LIB="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/lib"
TOOL="$LIB/hap-sign-tool.jar"
PASS="123456"
BUNDLE="com.edwin.githubmobile"
KEY_ALIAS="ghmobile-debug-key"
SUBJECT="C=CN,O=GithubMobile,OU=Dev,CN=GithubMobile Debug"
CA_SUBJECT="C=CN,O=OpenHarmony,OU=OpenHarmony Team,CN=OpenHarmony Application CA"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp "$LIB/OpenHarmony.p12" "$WORK/ks.p12"   # 不改动 SDK 原始文件

for alias in "openharmony application ca" "openharmony application root ca"; do
  keytool -exportcert -rfc -alias "$alias" -keystore "$WORK/ks.p12" \
    -storepass "$PASS" -file "$WORK/$(echo "$alias" | tr ' ' '_').cer" >/dev/null 2>&1
done
ROOT="$WORK/openharmony_application_root_ca.cer"
CA="$WORK/openharmony_application_ca.cer"

# 1) 生成应用密钥对，并由 OpenHarmony Application CA 签发证书链
java -jar "$TOOL" generate-keypair -keyAlias "$KEY_ALIAS" -keyPwd "$PASS" \
  -keyAlg ECC -keySize NIST-P-256 -keystoreFile "$WORK/ks.p12" -keystorePwd "$PASS" >/dev/null
java -jar "$TOOL" generate-app-cert -keyAlias "$KEY_ALIAS" -keyPwd "$PASS" \
  -issuer "$CA_SUBJECT" -issuerKeyAlias "openharmony application ca" -issuerKeyPwd "$PASS" \
  -subject "$SUBJECT" -validity 3650 -signAlg SHA256withECDSA \
  -rootCaCertFile "$ROOT" -subCaCertFile "$CA" -outForm certChain \
  -outFile "$WORK/app-chain.cer" -keystoreFile "$WORK/ks.p12" -keystorePwd "$PASS" \
  -issuerKeystoreFile "$WORK/ks.p12" -issuerKeystorePwd "$PASS" >/dev/null

# 2) profile：写入 bundle-name、设备白名单，以及上面签出的应用证书
python3 - "$WORK/profile.json" "$WORK/app-chain.cer" "$BUNDLE" "${UDIDS[@]:-}" <<'PY'
import json, sys
out, chain, bundle = sys.argv[1], sys.argv[2], sys.argv[3]
udids = [u for u in sys.argv[4:] if u]
tpl = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/lib/UnsgnedDebugProfileTemplate.json"
d = json.load(open(tpl))
text = open(chain).read()
leaf = text.split("-----END CERTIFICATE-----")[0] + "-----END CERTIFICATE-----\n"
d["bundle-info"]["bundle-name"] = bundle
d["bundle-info"]["developer-id"] = "GithubMobile"
d["bundle-info"]["development-certificate"] = leaf
if udids:
    d["debug-info"]["device-ids"] = udids
    d["debug-info"]["device-id-type"] = "udid"
json.dump(d, open(out, "w"), ensure_ascii=False, indent=2)
print(f"profile: bundle={bundle} udids={udids or '(模板默认)'}")
PY

# 3) 签 profile / 4) 签 HAP
java -jar "$TOOL" sign-profile -keyAlias "openharmony application profile release" \
  -signAlg SHA256withECDSA -mode localSign -profileCertFile "$LIB/OpenHarmonyProfileRelease.pem" \
  -inFile "$WORK/profile.json" -keystoreFile "$WORK/ks.p12" \
  -outFile "$WORK/profile.p7b" -keyPwd "$PASS" -keystorePwd "$PASS" >/dev/null

java -jar "$TOOL" sign-app -keyAlias "$KEY_ALIAS" -signAlg SHA256withECDSA -mode localSign \
  -appCertFile "$WORK/app-chain.cer" -profileFile "$WORK/profile.p7b" \
  -inFile "$IN" -keystoreFile "$WORK/ks.p12" \
  -outFile "$OUT" -keyPwd "$PASS" -keystorePwd "$PASS" >/dev/null

echo "已签名: $OUT"
