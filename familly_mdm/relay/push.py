"""Outbound notifications. Only the provider receives its own device identifier."""

import os
import re
import sys
import time
from pathlib import Path


ALERT = {
    "title": "Demande d’installation",
    "body": "Ouvrez l’application pour accepter ou refuser la demande.",
}
KIND = "install_request"
REGISTRATION = re.compile(r"apns(?:-sandbox)?:(?:[a-fA-F0-9]{2}){16,256}")


class InvalidDevice(Exception):
    """The provider no longer knows this device."""


class Rejected(Exception):
    """The provider rejected the alert permanently."""


class Retry(Exception):
    """The provider requests a minimum delay, in seconds."""


def check_response(response, apns=False):
    status = response.status_code
    if status == 200:
        return
    if status == 429 or status >= 500:
        delay = response.headers.get("Retry-After", "")
        raise Retry(max(900 if apns and status >= 500 else 60,
                        int(delay) if delay.isdigit() else 0))
    if status == 410 and apns:
        raise InvalidDevice
    try:
        error = response.json()
        if apns:
            if error.get("reason") in ("BadDeviceToken", "DeviceTokenNotForTopic", "Unregistered"):
                raise InvalidDevice
    except ValueError:
        pass
    raise Rejected


class Apple:
    def __init__(self, sandbox, key, key_id, team_id):
        import httpx
        import jwt

        self.http = httpx.Client(http2=True, timeout=12)
        host = "api.sandbox.push.apple.com" if sandbox else "api.push.apple.com"
        self.url = f"https://{host}/3/device/"
        self.key = Path(key).read_bytes()
        self.key_id, self.team_id = key_id, team_id
        self.encode = jwt.encode
        self.renew()

    def renew(self):
        now = int(time.time())
        self.bearer = self.encode(
            {"iss": self.team_id, "iat": now}, self.key, algorithm="ES256",
            headers={"kid": self.key_id},
        )
        self.renew_at = now + 45 * 60

    def send(self, token):
        if time.time() >= self.renew_at:
            self.renew()
        response = self.http.post(
            self.url + token,
            headers={
                "authorization": "bearer " + self.bearer,
                "apns-topic": "org.familly.mdm.parent",
                "apns-push-type": "alert",
                "apns-priority": "10",
                "apns-expiration": str(int(time.time()) + 3600),
            },
            json={"kind": KIND, "aps": {"alert": ALERT, "sound": "default"}},
        )
        check_response(response, apns=True)


def configured_providers():
    providers = {}
    for name, prefix in (("apns", "FAMILLY_APNS_"), ("apns-sandbox", "FAMILLY_APNS_SANDBOX_")):
        path = os.getenv(prefix + "KEY_FILE")
        if path:
            try:
                providers[name] = Apple(
                    name == "apns-sandbox", path, os.environ[prefix + "KEY_ID"],
                    os.environ["FAMILLY_APNS_TEAM_ID"],
                )
            except Exception:
                print(f"Configuration {name} invalide, notifications désactivées.", file=sys.stderr)
    return providers
