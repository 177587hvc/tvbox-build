#!/bin/bash
# TVBox 自建打包脚本 v24：clone -> patch -> build -> sign(固定密钥) -> release
set -o pipefail
ROOT="${GITHUB_WORKSPACE:-$PWD}"
LOG="$ROOT/build-log.txt"
: > "$LOG"
stage() { echo "== stage: $1" | tee -a "$LOG"; }
say() { echo ">> $*" | tee -a "$LOG"; }
set -e
trap 'rc=$?; echo "!! FAIL line $LINENO rc=$rc" | tee -a "$LOG"' ERR

stage env
if [ -x /usr/lib/jvm/temurin-11-jdk-amd64/bin/java ]; then
  export JAVA_HOME=/usr/lib/jvm/temurin-11-jdk-amd64
fi
if [ ! -x "$JAVA_HOME/bin/java" ]; then
  export JAVA_HOME=$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")
fi
export PATH=$JAVA_HOME/bin:$PATH
export ANDROID_HOME=${ANDROID_HOME:-/usr/local/lib/android/sdk}
export ANDROID_SDK_ROOT=$ANDROID_HOME
say "JAVA_HOME=$JAVA_HOME"
java -version 2>&1 | tee -a "$LOG" || true
say "ANDROID_HOME=$ANDROID_HOME"
ls "$ANDROID_HOME/platforms" 2>&1 | tail -5 | tee -a "$LOG" || true
ls -d "$ANDROID_HOME"/build-tools/* 2>/dev/null | tail -3 | tee -a "$LOG" || true
say "pwd=$(pwd)"
df -h . | tee -a "$LOG" || true

stage clone
say "removing old dir"
rm -rf TVBoxOSC
say "cloning"
git clone https://github.com/q215613905/TVBoxOS.git TVBoxOSC 2>&1 | tail -5 | tee -a "$LOG" || true
say "clone done"
cd TVBoxOSC
say "checkout"
git checkout 89ec1b7504426b3ff5e9d0996c3bbf50c9d2eff0 2>&1 | tail -3 | tee -a "$LOG" || true

stage patch
curl -sSL -o /tmp/source.patch "https://aka.doubaocdn.com/s/Vt6YeWLDoe" -w "patch code=%{http_code} bytes=%{size_download}\n" 2>&1 | tee -a "$LOG"
echo "d4dba0dc78ebeff262f39a68307c6e998069407b80b1e5c3dcfe0e03da9c9c3f  /tmp/source.patch" | sha256sum -c - 2>&1 | tee -a "$LOG"
git apply --whitespace=nowarn /tmp/source.patch 2>&1 | tee -a "$LOG" || { say "git apply failed, try patch -p1"; patch -p1 --batch < /tmp/source.patch 2>&1 | tail -20 | tee -a "$LOG"; }
ls -l app/src/main/java/com/github/tvbox/osc/api/BiliDanmaku.java 2>&1 | tee -a "$LOG"

stage tweak
grep -n "versionName\|versionCode" app/build.gradle | head -3 | tee -a "$LOG" || true

stage build
chmod +x gradlew
say "gradle start"
set +e
./gradlew :app:assembleJava32Release --no-daemon --stacktrace > /tmp/gradle.out 2>&1
rc=$?
set -e
grep -n "error: " /tmp/gradle.out | head -30 | tee -a "$LOG" || true
grep -n -A8 "What went wrong" /tmp/gradle.out | head -60 | tee -a "$LOG" || true
grep -n "Execution failed\|FAILURE\|Could not resolve\|Unsupported class" /tmp/gradle.out | head -10 | tee -a "$LOG" || true
tail -60 /tmp/gradle.out | tee -a "$LOG"
say "gradle rc=$rc"
if [ $rc -ne 0 ]; then echo "GRADLE_FAIL" >> "$LOG"; exit $rc; fi
ls -l app/build/outputs/apk/java32/release/ 2>&1 | tee -a "$LOG"

stage sign
set +e
BT=$(ls -d "$ANDROID_HOME"/build-tools/* 2>/dev/null | sort -V | tail -1)
say "BUILD_TOOLS=$BT"
curl -sSL -o /tmp/tvbox.jks.b64 "https://raw.githubusercontent.com/177587hvc/tvbox-build/main/keystore/tvbox.jks.b64" -w "ks code=%{http_code} bytes=%{size_download}\n" 2>&1 | tee -a "$LOG"
base64 -d /tmp/tvbox.jks.b64 > /tmp/tvbox.jks
keytool -list -v -keystore /tmp/tvbox.jks -storepass tvbox123 2>&1 | grep -i "sha256\|alias" | head -3 | tee -a "$LOG"
UNSIGNED=$(ls app/build/outputs/apk/java32/release/*.apk 2>/dev/null | head -1)
say "UNSIGNED=$UNSIGNED"
OUT="$ROOT/TVBox_patched_java32.apk"
"$BT/zipalign" -p -f 4 "$UNSIGNED" /tmp/aligned.apk 2>&1 | tee -a "$LOG"
"$BT/apksigner" sign --ks /tmp/tvbox.jks --ks-pass pass:tvbox123 --key-pass pass:tvbox123 \
  --v1-signing-enabled true --v2-signing-enabled true \
  --out "$OUT" /tmp/aligned.apk 2>&1 | tee -a "$LOG"
"$BT/apksigner" verify --print-certs "$OUT" 2>&1 | tee -a "$LOG"
ls -l "$OUT" | tee -a "$LOG"
sha256sum "$OUT" | tee -a "$LOG"

stage release
gh -R "$GITHUB_REPOSITORY" release create "build-$RUN_ID" --title "build-$RUN_ID" --notes "auto build" 2>&1 | tail -3 | tee -a "$LOG" || true
gh -R "$GITHUB_REPOSITORY" release upload "build-$RUN_ID" "$OUT" --clobber 2>&1 | tail -3 | tee -a "$LOG" || true

stage done
say "finished"
