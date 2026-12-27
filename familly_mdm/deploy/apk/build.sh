#!/usr/bin/env bash
# À exécuter dans un checkout propre, sans clé de signature.
set -euo pipefail
cd "$(dirname "$0")/../.."
test ! -e android/key.properties || { echo "Une compilation isolée sans key.properties est requise." >&2; exit 1; }
: "${FAMILLY_UPDATE_ORIGIN:?Origine HTTPS de publication requise}"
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
    flags=(--no-daemon -PfamillyIsolatedBuild=true -Ptarget-platform=android-arm,android-arm64,android-x64 -Ptree-shake-icons=true)
    ./gradlew "${flags[@]}" :app:testDebugUnitTest :app:assembleRelease
    ./gradlew "${flags[@]}" -PfamillyParentOnly=true :app:assembleRelease
)
test -s build/app/outputs/apk/release/app-release-unsigned.apk
test -s build/app-parent/outputs/apk/release/app-release-unsigned.apk
printf '%s\n' "$version_code" > build/version-code.txt
