# syntax=docker/dockerfile:1
FROM ghcr.io/cirruslabs/android-sdk:36@sha256:f9b3ea9ed2b5fc9522adae82c7b4622ab7aa54207ef532c8e615a347dca08f31 AS android
ENV FAMILLY_UPDATE_ORIGIN=https://mdm.corevault.fr
# Coolify complète les RUN sans montage explicite avec tous les secrets.
# Avant la signature, seules les valeurs publiques du commit et du client Firebase sont admises.
RUN --mount=type=secret,id=SOURCE_COMMIT apt-get update && \
    apt-get install -y --no-install-recommends python3-qrcode python3-pil xz-utils
WORKDIR /work

FROM android AS exercises
COPY tool/publish_exercises.py tool/exercise_bank.py tool/
COPY tool/lessons/ tool/lessons/
COPY android/app/src/main/assets/exercises.json android/app/src/main/assets/exercises.zip android/app/src/main/assets/
RUN --mount=type=secret,id=SOURCE_COMMIT --network=none \
    python3 -B tool/publish_exercises.py --check-sources /public

FROM android AS compile
ENV CI=true PATH="/opt/flutter/bin:${PATH}"
RUN --mount=type=secret,id=SOURCE_COMMIT test "$(uname -m)" = x86_64 && \
    git clone --depth 1 --branch 3.50.4 https://github.com/flutter/flutter.git /opt/flutter && \
    test "$(git -C /opt/flutter rev-parse HEAD)" = fd84ba6db81a704a5cc59ea539c3ecc244c930b3 && \
    sdkmanager "ndk;28.2.13676358" "cmake;3.22.1" && flutter precache --android
COPY pubspec.yaml pubspec.lock .metadata analysis_options.yaml ./
COPY android/build.gradle.kts android/settings.gradle.kts android/gradle.properties android/
COPY android/gradle/wrapper/gradle-wrapper.properties android/gradle/wrapper/
COPY android/app/build.gradle.kts android/app/
COPY android/app/src/ android/app/src/
COPY lib/ lib/
COPY test/ test/
COPY deploy/apk/build.sh deploy/apk/
RUN --mount=type=secret,id=SOURCE_COMMIT \
    --mount=type=secret,id=FAMILLY_FIREBASE_APP_ID \
    --mount=type=secret,id=FAMILLY_FIREBASE_API_KEY \
    --mount=type=secret,id=FAMILLY_FIREBASE_PROJECT_ID \
    --mount=type=secret,id=FAMILLY_FIREBASE_SENDER_ID \
    --mount=type=cache,target=/root/.gradle,sharing=locked \
    --mount=type=cache,target=/root/.pub-cache,sharing=locked bash deploy/apk/build.sh

FROM android AS sign
COPY --from=compile /work/build/app/outputs/apk/release/app-release-unsigned.apk unsigned.apk
COPY --from=compile /work/build/version-code.txt ./
COPY android/mdm-certificate.sha256 android/
COPY tool/provision.py tool/publish_apk.py tool/
COPY deploy/apk/index.html deploy/apk/
RUN --mount=type=secret,id=FAMILLY_KEYSTORE_B64,required=true \
    --mount=type=secret,id=FAMILLY_STORE_PASSWORD,required=true \
    --mount=type=tmpfs,target=/tmp --network=none \
    python3 -B tool/publish_apk.py unsigned.apk version-code.txt /run/secrets /public

FROM caddy:2-alpine
COPY deploy/apk/Caddyfile /etc/caddy/Caddyfile
COPY --from=sign /public/ /srv/release/
COPY --from=exercises /public/exercises/ /srv/release/exercises/
USER 65534:65534
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD wget -qO- http://127.0.0.1:8080/version.json >/dev/null || exit 1
