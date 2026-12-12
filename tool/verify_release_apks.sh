set -euo pipefail

directory="${1:?APK directory required}"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Android SDK required}}"
tools="$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)"
certificate=61c011cfaec07717a9767bedb177de6217f6eadda19fd53f96eb21630a9a0790
expected_version="${BUILD_NAME:-$(awk '/^version:/{split($2,parts,"+"); print parts[1]}' pubspec.yaml)}"
expected_code="${BUILD_NUMBER:-$(awk '/^version:/{split($2,parts,"+"); print parts[2]}' pubspec.yaml)}"
[[ "$expected_code" =~ ^[0-9]+$ && "$expected_code" -gt 2611221 ]] || {
  echo "Expected a versionCode above 2611221" >&2
  exit 1
}
apks=("$directory"/*-release.apk)
[[ "${#apks[@]}" == 3 ]] || { echo 'Expected three release APKs' >&2; exit 1; }

for abi in arm64-v8a armeabi-v7a x86_64; do
  apk="$directory/app-$abi-release.apk"
  signer="$("$tools/apksigner" verify --print-certs "$apk")"
  digest="$(awk '/^(V[0-9.]+ )?Signer( #[0-9]+)?:? certificate SHA-256 digest:/{print tolower($NF)}' <<< "$signer" | sort -u)"
  [[ "$digest" == "$certificate" ]] || { echo "Unexpected signing certificate for $abi" >&2; exit 1; }
  metadata="$("$tools/aapt" dump badging "$apk")"
  package="package: name='com.vidbee.vidbee_flutter' versionCode='$expected_code' versionName='$expected_version'"
  [[ "$metadata" == "$package"* ]] || { echo "Unexpected application ID or version for $abi" >&2; exit 1; }
  grep -Fxq "native-code: '$abi'" <<< "$metadata" || { echo "Wrong architecture for $abi" >&2; exit 1; }
  echo "$abi: $expected_version ($expected_code), signer SHA-256 $digest"
  sha256sum "$apk"
done
