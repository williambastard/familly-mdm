#!/usr/bin/env bash
# À exécuter dans un checkout propre, sans clé de signature.
set -euo pipefail
cd "$(dirname "$0")/../.."
test ! -e android/key.properties || { echo "Une compilation isolée sans key.properties est requise." >&2; exit 1; }
: "${FAMILLY_UPDATE_ORIGIN:?Origine HTTPS de publication requise}"
# Public client identifiers embedded in the APK. Never mount provider credentials here.
for name in FAMILLY_FIREBASE_APP_ID FAMILLY_FIREBASE_API_KEY FAMILLY_FIREBASE_PROJECT_ID FAMILLY_FIREBASE_SENDER_ID; do
    if [[ -f /run/secrets/$name ]]; then
        export "$name=$(cat "/run/secrets/$name")"
    fi
done
# Secondes depuis 2020 UTC. Coolify sérialise les compilations de cette application.
version_code=$(($(date +%s) - 1577836800))
(( version_code > 1 && version_code <= 2100000000 ))
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
# Flutter génère local.properties et restaure le wrapper Gradle absent de Git.
flutter build apk --release --config-only --no-pub --build-number="$version_code"
(
    cd android
    ./gradlew --no-daemon :app:testDebugUnitTest :app:assembleRelease \
        -PfamillyIsolatedBuild=true -Ptarget-platform=android-arm,android-arm64,android-x64 -Ptree-shake-icons=true
)
test -s build/app/outputs/apk/release/app-release-unsigned.apk
printf '%s\n' "$version_code" > build/version-code.txt
