"""Server-only Managed Google Play installs on dedicated AMAPI policies."""

import hashlib
import re


_API = "https://androidmanagement.googleapis.com/v1/"
_SCOPE = "https://www.googleapis.com/auth/androidmanagement"
_TIMEOUT = 12
_DEVICE_FIELDS = (
    "devices(name,state,appliedState,managementMode,policyName,appliedPolicyName),"
    "nextPageToken"
)
_POLICY_FIELDS = "name,installAppsDisabled,kioskCustomLauncherEnabled,applications"


class ManagementError(Exception):
    """Only log the local code. Google responses can contain private data."""

    def __init__(self, code: str, retryable: bool = False):
        super().__init__(code)
        self.code = code
        self.retryable = retryable


def policy_target(policy):
    return hashlib.sha256(policy.encode("utf-8")).hexdigest()


def _applications(data, policy):
    if data.get("name") != policy:
        raise ManagementError("policy_mismatch")
    if data.get("installAppsDisabled", False) is not False:
        raise ManagementError("installs_disabled")
    if data.get("kioskCustomLauncherEnabled", False) is not False:
        raise ManagementError("kiosk_policy")
    apps = data.get("applications", [])
    if not isinstance(apps, list):
        raise ManagementError("invalid_policy")
    by_name = {}
    for app in apps:
        name = app.get("packageName") if isinstance(app, dict) else None
        if not isinstance(name, str) or not name or name in by_name:
            raise ManagementError("invalid_policy")
        roles = app.get("roles", [])
        if not isinstance(roles, list) or not all(isinstance(role, dict) for role in roles):
            raise ManagementError("invalid_policy")
        if app.get("installType") == "KIOSK" or any(
            role.get("roleType") == "KIOSK" for role in roles
        ):
            raise ManagementError("kiosk_policy")
        by_name[name] = app
    # Check live opt-in both before a write (including retries) and in its result.
    companion = by_name.get("org.familly.mdm", {})
    config = companion.get("managedConfiguration")
    if (
        companion.get("installType") not in ("FORCE_INSTALLED", "REQUIRED_FOR_SETUP")
        or companion.get("disabled", False) is not False
        or not isinstance(config, dict)
        or config.get("famillyManagedPlay") is not True
        or config.get("famillyManagedPlayTarget") != policy_target(policy)
    ):
        raise ManagementError("companion_disabled")
    return by_name


class AndroidManagement:
    def __init__(self):
        # Keep the optional integration out of the ordinary relay startup path.
        try:
            import google.auth
            from google.auth.exceptions import TransportError
            from google.auth.transport.requests import AuthorizedSession, Request
            from requests.exceptions import RequestException

            class AuthRequest(Request):
                def __call__(self, *args, **kwargs):
                    kwargs["allow_redirects"] = False
                    kwargs.setdefault("timeout", _TIMEOUT)
                    return super().__call__(*args, **kwargs)

            auth = AuthRequest()
            credentials, _ = google.auth.default(scopes=[_SCOPE], request=auth)
            self._http = AuthorizedSession(credentials, auth_request=auth, max_refresh_attempts=1)
            self._network_errors = (TransportError, RequestException)
        except Exception:
            raise ManagementError("credentials") from None

    def _request(self, method, resource, **kwargs):
        try:
            response = self._http.request(
                method, _API + resource, timeout=_TIMEOUT, allow_redirects=False, **kwargs,
            )
        except self._network_errors:
            raise ManagementError("transport", retryable=True) from None
        except Exception as exc:
            raise ManagementError("authentication", bool(getattr(exc, "retryable", False))) from None
        status = response.status_code
        if status != 200:
            raise ManagementError(f"http_{status}", status in (408, 409, 429) or status >= 500)
        try:
            result = response.json()
        except ValueError:
            raise ManagementError("invalid_response") from None
        if not isinstance(result, dict):
            raise ManagementError("invalid_response")
        return result

    def device_for_policy(self, policy: str, expected=None) -> str:
        """Find the single active, fully managed device using this policy."""
        match = re.fullmatch(r"(enterprises/[A-Za-z0-9_-]+)/policies/[A-Za-z0-9_-]+", policy)
        if not match:
            raise ManagementError("invalid_binding")
        if policy.endswith("/default"):
            raise ManagementError("default_policy")
        enterprise = match[1]
        device_name = re.compile(enterprise + r"/devices/[A-Za-z0-9_-]+")
        if expected is not None and not device_name.fullmatch(expected):
            raise ManagementError("invalid_binding")
        # A previous assignment may still be effective until the next sync.
        params = {"pageSize": 100, "fields": _DEVICE_FIELDS}
        tokens = set()
        found = None
        while True:
            page = self._request("GET", enterprise + "/devices", params=params)
            devices = page.get("devices", [])
            if not isinstance(devices, list):
                raise ManagementError("invalid_devices")
            for item in devices:
                name = item.get("name") if isinstance(item, dict) else None
                if not isinstance(name, str) or not device_name.fullmatch(name):
                    raise ManagementError("invalid_devices")
                desired, applied = item.get("policyName"), item.get("appliedPolicyName")
                if policy not in (desired, applied):
                    if name == expected:
                        raise ManagementError("policy_mismatch")
                    continue
                if found or (expected is not None and name != expected):
                    raise ManagementError("shared_policy")
                if desired != policy:
                    raise ManagementError("policy_mismatch")
                if item.get("managementMode") != "DEVICE_OWNER" or item.get("state") != "ACTIVE":
                    raise ManagementError("ineligible_device")
                if applied != policy or item.get("appliedState") != "ACTIVE":
                    raise ManagementError("device_sync_pending", retryable=True)
                found = name
            token = page.get("nextPageToken", "")
            if not isinstance(token, str) or token in tokens:
                raise ManagementError("invalid_pagination")
            if not token:
                break
            tokens.add(token)
            params = {**params, "pageToken": token}
        if not found:
            raise ManagementError("device_missing")
        return found

    def force_install(self, device: str, policy: str, package: str) -> None:
        """Request installation. The result confirms policy acceptance only."""
        if not device:
            raise ManagementError("invalid_binding")
        self.device_for_policy(policy, expected=device)
        result = self._request("GET", policy, params={"fields": _POLICY_FIELDS})
        apps = _applications(result, policy)
        target = apps.get(package, {"packageName": package})
        if target.get("disabled", False) is not False:
            raise ManagementError("app_disabled")
        mode = target.get("installType", "INSTALL_TYPE_UNSPECIFIED")
        if mode == "FORCE_INSTALLED":
            return
        if mode not in ("INSTALL_TYPE_UNSPECIFIED", "AVAILABLE", "PREINSTALLED"):
            raise ManagementError("install_conflict")
        # The API replaces the whole repeated field, including managed app
        # configuration. This relay must be the policy's only writer.
        apps[package] = {**target, "installType": "FORCE_INSTALLED"}
        if len(apps) > 3000:
            raise ManagementError("policy_full")
        result = self._request(
            "PATCH", policy, params={"updateMask": "applications", "fields": _POLICY_FIELDS},
            json={"applications": list(apps.values())},
        )
        saved = _applications(result, policy)
        if (
            saved.keys() != apps.keys()
            or saved[package].get("installType") != "FORCE_INSTALLED"
            or saved[package].get("disabled", False) is not False
        ):
            raise ManagementError("policy_not_confirmed")
