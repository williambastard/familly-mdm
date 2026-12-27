"""Vérifie le site et le relais via Caddy, sans identifiant de famille ni jeton."""

from http.client import HTTPConnection


def check(path, expected):
    connection = HTTPConnection("127.0.0.1", 8080, timeout=2)
    try:
        connection.request("GET", path)
        response = connection.getresponse()
        if response.status != expected:
            raise SystemExit(f"{path} a répondu HTTP {response.status}, attendu {expected}.")
    finally:
        connection.close()


check("/", 200)
check("/version.json", 200)
check("/version-parent.json", 200)
check("/v1/00000000000000000000000000000000/requests", 401)
