#!/usr/bin/env bash
# APK de démonstration sans permissions. Une nouvelle clé de test est générée
# à chaque exécution. Désinstaller l’exemple précédent avant de le remplacer.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
if [[ -z "$sdk" || ! -d "$sdk" ]]; then
    echo "Définissez ANDROID_HOME avec le chemin du SDK Android." >&2
    exit 1
fi
if [[ -z "${JAVA_HOME:-}" && -d "/Applications/Android Studio.app/Contents/jbr/Contents/Home" ]]; then
    export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi
if [[ -n "${JAVA_HOME:-}" ]]; then export PATH="$JAVA_HOME/bin:$PATH"; fi

tools=
platform=
for dir in "$sdk"/build-tools/*; do
    if [[ -x "$dir/apksigner" && "${dir##*/}" != *-* ]]; then tools=$dir; fi
done
for jar in "$sdk"/platforms/android-*/android.jar; do
    if [[ -f "$jar" ]]; then platform=$jar; fi
done
if [[ -z "$tools" || -z "$platform" ]]; then
    echo "Installez une plateforme Android et les Android SDK Build-Tools stables." >&2
    exit 1
fi

mkdir -p "$root/build"
work=$(mktemp -d "$root/build/sample.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="org.familly.sample" android:versionCode="1" android:versionName="1.0">
    <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="35" />
    <application android:label="Exemple Famille" android:allowBackup="false">
        <activity android:name=".SampleActivity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
XML
cat > SampleActivity.java <<'JAVA'
package org.familly.sample;

public final class SampleActivity extends android.app.Activity {
    @Override protected void onCreate(android.os.Bundle state) {
        super.onCreate(state);
        android.widget.TextView message = new android.widget.TextView(this);
        message.setGravity(android.view.Gravity.CENTER);
        message.setTextSize(20);
        message.setText("L’application de test est installée.");
        setContentView(message);
    }
}
JAVA

javac --release 11 -encoding UTF-8 -classpath "$platform" -d . SampleActivity.java
"$tools/d8" --min-api 29 --lib "$platform" org/familly/sample/SampleActivity.class
"$tools/aapt2" link -I "$platform" --manifest AndroidManifest.xml -o sample.apk
zip -q sample.apk classes.dex
"$tools/zipalign" 4 sample.apk aligned.apk
keytool -genkeypair -alias sample -keyalg RSA -keysize 2048 -validity 30 \
    -keystore sample.p12 -storetype PKCS12 -storepass android -dname "CN=Familly Sample Test"

apksigner=("$tools/apksigner")
if java --enable-native-access=ALL-UNNAMED -version >/dev/null 2>&1; then
    # Le lanceur apksigner remplace -J par un tiret pour transmettre l’option à Java.
    apksigner+=(-J-enable-native-access=ALL-UNNAMED)
fi
"${apksigner[@]}" sign --ks sample.p12 --ks-pass pass:android --v4-signing-enabled false \
    --out signed.apk aligned.apk
"${apksigner[@]}" verify --print-certs signed.apk
mv signed.apk "$root/build/approval-sample.apk"
echo "$root/build/approval-sample.apk"
