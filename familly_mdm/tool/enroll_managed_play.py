#!/usr/bin/env python3
"""Inscrire un appareil appartenant à une organisation Android Enterprise éligible."""

import argparse
import json
import os
from pathlib import Path
import re
import secrets
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
from android_management import AndroidManagement, ManagementError, policy_target


PACKAGE = "org.familly.mdm"
OPT_IN = "famillyManagedPlay"
TARGET = "famillyManagedPlayTarget"
USAGE = "PERSONAL_USAGE_DISALLOWED"


class Enrollment(AndroidManagement):
    """Les opérations d’inscription restent locales à l’outil d’administration."""

    def new_qr(self, enterprise):
        if not re.fullmatch(r"enterprises/[A-Za-z0-9_-]+", enterprise):
            raise ManagementError("invalid_enterprise")
        app = enterprise + "/applications/" + PACKAGE
        info = self._request("GET", app, params={"fields": "name,managedProperties(key,type)"})
        properties = info.get("managedProperties", [])
        if info.get("name") != app or not isinstance(properties, list) or not all(
            any(isinstance(p, dict) and p.get("key") == key and p.get("type") == kind for p in properties)
            for key, kind in ((OPT_IN, "BOOL"), (TARGET, "STRING"))
        ):
            raise ManagementError("companion_unavailable")

        # PATCH crée ou remplace. Ne jamais accepter de nom choisi par l’appelant.
        policy = enterprise + "/policies/familly-" + secrets.token_hex(16)
        try:
            self._request("GET", policy, params={"fields": "name"})
        except ManagementError as error:
            if error.code != "http_404":
                raise
        else:
            raise ManagementError("policy_exists")
        companion = {
            "packageName": PACKAGE, "installType": "FORCE_INSTALLED",
            "managedConfiguration": {OPT_IN: True, TARGET: policy_target(policy)},
        }
        saved = self._request(
            "PATCH", policy, params={
                "fields": "name,applications(packageName,installType,managedConfiguration)",
                "updateMask": "applications",
            },
            json={"applications": [companion]},
        )
        print(policy, flush=True)
        if saved.get("name") != policy or saved.get("applications") != [companion]:
            raise ManagementError("policy_not_confirmed")

        token = self._request(
            "POST", enterprise + "/enrollmentTokens",
            params={"fields": "policyName,allowPersonalUsage,oneTimeOnly,qrCode"},
            json={
                "policyName": policy, "duration": "900s",
                "oneTimeOnly": True, "allowPersonalUsage": USAGE,
            },
        )
        qr = token.get("qrCode")
        payload = json.loads(qr) if isinstance(qr, str) else None
        bundle = (payload.get("android.app.extra.PROVISIONING_ADMIN_EXTRAS_BUNDLE")
                  if isinstance(payload, dict) else None)
        if (
            token.get("policyName") != policy or token.get("oneTimeOnly") is not True
            or token.get("allowPersonalUsage") != USAGE or not isinstance(bundle, dict)
            or not bundle.get("com.google.android.apps.work.clouddpc.EXTRA_ENROLLMENT_TOKEN")
        ):
            raise ManagementError("invalid_token")
        return qr.encode("utf-8")


def create(enterprise, output):
    import qrcode

    # Réserver un fichier privé avant tout appel à Google, sans suivre de lien existant.
    with open(output, "xb", opener=lambda path, flags: os.open(path, flags, 0o600)) as stream:
        try:
            qr = Enrollment().new_qr(enterprise)
            qrcode.make(qr).save(stream, format="PNG")
            stream.flush()
        except BaseException:
            if os.path.samestat(os.fstat(stream.fileno()), output.lstat()):
                output.unlink()
            raise
    print("QR privé à usage unique, valable 15 minutes. Supprimez le PNG après inscription.",
          file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    enroll = commands.add_parser("creer", help="Créer une politique dédiée et un QR d’inscription")
    enroll.add_argument("entreprise", help="Nom complet enterprises/ID")
    enroll.add_argument("png", type=Path, help="Nouveau fichier PNG local privé")
    lookup = commands.add_parser("appareil", help="Retrouver l’appareil unique de la politique")
    lookup.add_argument("politique", help="Nom complet enterprises/ID/policies/ID")
    args = parser.parse_args()
    try:
        if args.command == "creer":
            create(args.entreprise, args.png)
        else:
            print(AndroidManagement().device_for_policy(args.politique))
    except ManagementError as error:
        message = {
            "credentials": "Vérifiez les identifiants Google ADC et les dépendances du relais.",
            "http_404": "Vérifiez l’entreprise et la publication de Familly dans Managed Google Play.",
            "companion_unavailable": "Vérifiez les réglages famillyManagedPlay et famillyManagedPlayTarget.",
            "device_missing": "Aucun appareil inscrit avec cette politique.",
            "shared_policy": "Plusieurs appareils utilisent cette politique.",
            "device_sync_pending": "Attendez la synchronisation de la politique puis réessayez.",
        }.get(error.code, "Opération Android Enterprise impossible.")
        parser.error(f"{message} ({error.code})")
    except FileExistsError:
        parser.error("Le fichier existe déjà. Choisissez un autre chemin.")
    except ImportError:
        parser.error("Installez le module Python qrcode[pil].")
    except (OSError, ValueError):
        parser.error("Impossible de produire le QR privé. Vérifiez le chemin et la réponse Google.")


if __name__ == "__main__":
    main()
