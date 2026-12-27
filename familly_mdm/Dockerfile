# syntax=docker/dockerfile:1
FROM ghcr.io/cirruslabs/android-sdk:36@sha256:f9b3ea9ed2b5fc9522adae82c7b4622ab7aa54207ef532c8e615a347dca08f31 AS android
ENV FAMILLY_UPDATE_ORIGIN=https://mdm.corevault.fr
# Coolify complète les RUN sans montage explicite avec tous les secrets.
# Avant la signature, seules les valeurs publiques du commit sont admises.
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
COPY assets/fonts/ assets/fonts/
COPY test/ test/
COPY relay/server.py relay/apk_archive.py relay/push.py relay/families.py relay/managed_play.py relay/android_management.py relay/
COPY deploy/apk/build.sh deploy/apk/
RUN --mount=type=secret,id=SOURCE_COMMIT \
    --mount=type=cache,target=/root/.gradle,sharing=locked \
    --mount=type=cache,target=/root/.pub-cache,sharing=locked bash deploy/apk/build.sh

FROM android AS sign
COPY --from=compile /work/build/app/outputs/apk/release/app-release-unsigned.apk unsigned.apk
COPY --from=compile /work/build/app-parent/outputs/apk/release/app-release-unsigned.apk parent-unsigned.apk
COPY --from=compile /work/build/version-code.txt ./
COPY android/mdm-certificate.sha256 android/
COPY tool/provision.py tool/publish_apk.py tool/parent_downloads.py tool/
COPY deploy/apk/index.html deploy/apk/
RUN --mount=type=secret,id=FAMILLY_KEYSTORE_B64,required=true \
    --mount=type=secret,id=FAMILLY_STORE_PASSWORD,required=true \
    --mount=type=tmpfs,target=/tmp --network=none \
    python3 -B tool/publish_apk.py unsigned.apk parent-unsigned.apk version-code.txt /run/secrets /public

FROM python:3.13-slim
WORKDIR /app
COPY relay/requirements.txt .
RUN --mount=type=secret,id=SOURCE_COMMIT \
    pip install --no-cache-dir -r requirements.txt && \
    install -d -o 65534 -g 65534 -m 700 /var/lib/sqlite /data
COPY --from=caddy:2-alpine /usr/bin/caddy /usr/bin/caddy
COPY relay/server.py relay/apk_archive.py relay/push.py relay/families.py relay/managed_play.py relay/android_management.py deploy/apk/serve.sh deploy/apk/healthcheck.py ./
COPY tool/parent_downloads.py deploy/apk/index.html ./
COPY deploy/apk/Caddyfile /etc/caddy/Caddyfile
COPY --from=sign /public/ /srv/release/
COPY --from=exercises /public/exercises/ /srv/release/exercises/
RUN --mount=type=secret,id=SOURCE_COMMIT chown 65534:65534 /srv/release/index.html
ENV FAMILLY_RELAY_DB=/var/lib/sqlite/push.sqlite3 FAMILLY_RELAY_REQUIRE_VOLUME=1
USER 65534:65534
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 CMD ["python", "-EBs", "/app/healthcheck.py"]
CMD ["/bin/bash", "/app/serve.sh"]
