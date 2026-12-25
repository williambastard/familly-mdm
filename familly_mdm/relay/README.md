# Relais familial facultatif

Ce petit service relaie les demandes et les décisions chiffrées par les téléphones. Le fichier APK reste sur le téléphone de l’enfant. Les deux téléphones doivent pouvoir joindre le même relais HTTPS. Une décision locale reste possible sans relais.

Le service conserve les messages en mémoire. Un redémarrage les efface. Chaque téléphone doit garder sa propre file et renvoyer les messages utiles en cas de perte. Le relais ne vérifie ni le contenu ni l’identité du parent. L’application doit authentifier chaque décision et la rattacher à la demande avant toute installation.

## Essai local

Depuis le dossier `relay/`, avec Python 3 et sa bibliothèque standard, exécutez les tests puis démarrez le serveur.

```sh
python3 -B -m unittest discover -v
export FAMILLY_RELAY_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
python3 -B server.py
```

Le serveur écoute sur `127.0.0.1:8080`. La variable `FAMILLY_RELAY_TOKEN` doit contenir au moins 32 caractères ASCII visibles sans espace. Pour conserver le même jeton entre plusieurs démarrages, enregistrez-le dans un gestionnaire de secrets et injectez-le au lancement. Utilisez un secret aléatoire distinct du mot de passe administrateur.

## Hébergement privé avec Docker

Placez un proxy inverse HTTPS sur le même hôte. Définissez `FAMILLY_RELAY_TOKEN` dans le terminal qui lance Docker. Le jeton ne doit apparaître ni dans le dépôt, ni dans l’image, ni dans une URL.

```sh
docker build -t familly-relay .
docker run --rm --name familly-relay --read-only --cap-drop=ALL \
  --security-opt=no-new-privileges -p 127.0.0.1:8080:8080 \
  -e FAMILLY_RELAY_TOKEN familly-relay
```

- Configurez le proxy pour transmettre les requêtes `GET` et `PUT` de `/v1/` à `http://127.0.0.1:8080`, avec le chemin d’origine, le champ `Authorization` et une longueur explicite pour les envois. Utilisez un certificat valide et reconnu par les téléphones.
- Désactivez la mise en cache et la journalisation des chemins, en-têtes et corps sur cette route. Limitez le débit, les connexions simultanées, le temps de lecture et les corps à 8 192 octets. Limitez l’accès au réseau familial ou à un VPN si possible.
- Configurez les téléphones avec la même URL de base HTTPS et le même jeton. Gardez une seule instance du relais, car sa mémoire est locale au processus.

Le serveur repose sur [http.server](https://docs.python.org/3/library/http.server.html), que Python déconseille en production. Réservez ce prototype à un usage privé derrière le proxy. Évitez toute exposition directe du port 8080. Le relais voit les adresses réseau, identifiants de canal et de message, sens, tailles et horaires des échanges. Toute personne possédant le jeton et un identifiant de canal peut lire ou remplacer les messages chiffrés du canal. En cas de fuite, remplacez le jeton côté serveur et sur les téléphones.

## Contrat HTTP

Chaque appel comporte l’en-tête `Authorization: Bearer <jeton>`. Les paramètres `channel` et `id` comportent chacun exactement 32 chiffres hexadécimaux minuscules. Le segment `direction` vaut `requests` ou `answers`.

| Méthode et chemin | Résultat |
| --- | --- |
| `PUT /v1/{channel}/{direction}/{id}` | Écrit ou remplace un message et renvoie le statut 204. Le corps `text/plain` de 1 à 8 192 octets ASCII exige un `Content-Length` explicite. |
| `GET /v1/{channel}/{direction}` | Renvoie le statut 200 et un tableau JSON de chaînes, de la dernière écriture à la plus ancienne. Une file vide renvoie `[]`. La lecture conserve les messages. |

La réécriture du même identifiant dans le même canal et le même sens remplace le contenu et fait repartir son délai de sept jours. La file conserve les 32 dernières écritures distinctes par canal et par sens, avec une limite de 2 048 messages sur l’ensemble du serveur. Quand une limite est atteinte, le message le plus ancien est évincé.

Un jeton absent ou incorrect donne le statut 401. Un chemin invalide donne 404. Pour un envoi refusé, les statuts 400, 411, 413 et 415 indiquent respectivement un corps ou un en-tête invalide, une longueur manquante, un message trop volumineux et un type de contenu incorrect.
