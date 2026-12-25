"""Incrémente la version Flutter dans le commit en cours, depuis la racine Git."""

import os
import re
import subprocess
import sys
from pathlib import Path

PUBSPEC = Path("familly_mdm/pubspec.yaml")
VERSION = re.compile(
    rb"^version:[ \t]+(\d+)\.(\d+)\.(\d+)\+(\d+)(?=[ \t]*(?:#.*)?\r?$)", re.M
)


def git(*args, data=None):
    return subprocess.check_output(["git", *args], input=data)


def changes_product(path):
    if path.endswith((".md", ".gitignore")) or path.startswith((
        "android/.kotlin/", "android/app/src/test/", "android/app/src/androidTest/",
        "ios/RunnerTests/", "macos/RunnerTests/", "relay/test_", "tool/test_",
    )):
        return False
    return path in {"pubspec.yaml", "pubspec.lock", "Dockerfile", ".dockerignore"} or path.startswith((
        "lib/", "assets/", "android/", "ios/", "linux/", "macos/", "web/", "windows/",
        "relay/", "deploy/", "tool/",
    ))


def version(content):
    matches = VERSION.findall(content)
    if len(matches) != 1:
        sys.exit("Version Flutter invalide dans pubspec.yaml. Format attendu X.Y.Z+N.")
    return tuple(map(int, matches[0]))


def replace_version(content, number):
    match = VERSION.search(content)
    return content[:match.start(1)] + number + content[match.end(4):]


def stage_version(indexed, number):
    # Un git add du fichier entier inclurait aussi les dépendances non indexées.
    blob = git("hash-object", "-w", "--stdin", data=replace_version(indexed, number)).strip()
    mode = git("ls-files", "--stage", "--", PUBSPEC).split()[0]
    git("update-index", "--cacheinfo", mode, blob, PUBSPEC)


def bump():
    paths = git("diff", "--cached", "--no-renames", "--name-only", "-z", "--relative=familly_mdm")
    if not any(changes_product(os.fsdecode(path)) for path in paths.split(b"\0")):
        return
    if git("diff", "--cached", "--diff-filter=A", "--name-only", "--", PUBSPEC):
        return  # Premier ajout du projet, aucune version précédente.

    major, minor, patch, build = version(git("show", f"HEAD:{PUBSPEC}"))
    indexed = git("show", f":{PUBSPEC}")
    current = version(indexed)
    # Une tentative de commit répétée ou une hausse manuelle ne doit pas compter deux fois.
    name = max((major, minor, patch + 1), current[:3])
    target = (*name, max(build + 1, current[3]))
    if target[3] > 2_100_000_000:
        sys.exit("Numéro de compilation Android trop élevé.")
    if target == current:
        return

    number = b"%d.%d.%d+%d" % target
    # La copie locale peut encore être en cours d’édition, voire supprimée.
    if not PUBSPEC.is_symlink() and PUBSPEC.is_file():
        local = PUBSPEC.read_bytes()
        if VERSION.findall(local) == VERSION.findall(indexed):
            PUBSPEC.write_bytes(replace_version(local, number))
    stage_version(indexed, number)
    print(f"Version Flutter {number.decode('ascii')}")
    if sys.argv[1:] == ["--merge"]:
        # Git a déjà figé l’arbre de la fusion automatique avant pre-merge-commit.
        sys.exit("Version de fusion préparée. Terminez avec git merge --continue.")


def sync_partial_commit():
    # Avec git commit -- <chemins>, Git restaure l’index initial après le commit.
    # Resynchroniser la version uniquement si elle est restée à celle du parent.
    if not git("diff", "--cached", "--diff-filter=M", "--name-only", "--", PUBSPEC):
        return
    indexed = git("show", f":{PUBSPEC}")
    previous = version(git("show", f"HEAD^:{PUBSPEC}"))
    committed = version(git("show", f"HEAD:{PUBSPEC}"))
    if version(indexed) == previous and committed > previous:
        stage_version(indexed, b"%d.%d.%d+%d" % committed)


if __name__ == "__main__":
    if sys.argv[1:] == ["--after-commit"]:
        sync_partial_commit()
    else:
        bump()
