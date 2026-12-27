#!/usr/bin/env python3
"""Vérifie et publie le catalogue d’exercices dans le dossier du site MDM."""

import argparse
import hashlib
import json
import tempfile
import unicodedata
from pathlib import Path

import exercise_bank as bank

SOURCE = Path(__file__).resolve().parents[1] / "android/app/src/main/assets/exercises.json"
ROUTE = "exercises/v1"
MAX_BYTES = 1024**2
SUBJECTS = {"maths", "geography", "svt", "physics", "history", "english"}
LEVELS = {"CE2", "CM1", "CM2", "6e", "5e", "4e"}
TEMPLATES = {
    "maths": {"add", "subtract", "multiply", "divide", "fraction", "percent", "priority", "equation"},
    "physics": {"conversion", "mass", "speed", "voltage"},
}


def _unique_keys(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("Clé JSON dupliquée dans les données d’exercices.")
    return obj


def decode(raw: bytes) -> dict:
    data = json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_keys)
    if not isinstance(data, dict):
        raise ValueError("Objet JSON attendu pour les exercices.")
    return data


def _cards_valid(subject, cards):
    if not isinstance(cards, list) or not 4 <= len(cards) <= 256:
        return False
    seen = {"question": set(), "answer": set()}
    for card in cards:
        if not isinstance(card, dict) or card.keys() != seen.keys():
            return False
        for field, text in card.items():
            limit = 120 if field == "answer" or subject == "english" else 300
            if (not isinstance(text, str) or not 0 < len(text) <= limit or text.strip() != text or
                    any(unicodedata.category(c) in {"Cc", "Cf", "Cs", "Zl", "Zp"} for c in text)):
                return False
            key = unicodedata.normalize("NFKC", text).lower()
            if key in seen[field]:
                return False
            seen[field].add(key)
    return True


def _templates_valid(subject, templates):
    if not isinstance(templates, list) or not 1 <= len(templates) <= 16:
        return False
    seen = set()
    for entry in templates:
        if (not isinstance(entry, dict) or entry.keys() != {"type", "a", "b"} or
                not isinstance(entry["type"], str) or entry["type"] not in TEMPLATES.get(subject, ())):
            return False
        for pair in (entry["a"], entry["b"]):
            if (not isinstance(pair, list) or len(pair) != 2 or not all(type(v) is int for v in pair)
                    or not 2 <= pair[0] <= pair[1] <= 1000):
                return False
        seen.add((entry["type"], *entry["a"], *entry["b"]))
    return len(seen) == len(templates)


def catalog_manifest(raw: bytes) -> dict:
    if not 0 < len(raw) <= MAX_BYTES:
        raise ValueError("Le catalogue d’exercices doit contenir de 1 octet à 1 Mio.")
    data = decode(raw)
    if (data.keys() != {"schema", "version", "subjects"} or
            type(data["schema"]) is not int or data["schema"] != 1 or
            type(data["version"]) is not int or not 1 <= data["version"] < 2**63 or
            not isinstance(data["subjects"], dict) or data["subjects"].keys() != SUBJECTS):
        raise ValueError("Schéma, version ou matières du catalogue d’exercices incorrects.")
    for subject, levels in data["subjects"].items():
        if not isinstance(levels, dict) or levels.keys() != LEVELS:
            raise ValueError(f"Niveaux manquants ou inconnus pour {subject}.")
        for level, group in levels.items():
            if (not isinstance(group, dict) or not group or group.keys() - {"cards", "templates"} or
                    "cards" in group and not _cards_valid(subject, group["cards"]) or
                    "templates" in group and not _templates_valid(subject, group["templates"])):
                raise ValueError(f"Exercices invalides en {subject} pour le niveau {level}.")
    return {"schema": 1, "version": data["version"], "sizeBytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest()}


def _check_version(folder, metadata):
    folder.mkdir(parents=True, exist_ok=True)
    previous = folder / "manifest.json"
    if previous.exists():
        published = decode(previous.read_bytes())
        version = published.get("version")
        if type(version) is not int or (published != metadata and version >= metadata["version"]):
            raise ValueError("Augmentez la version du catalogue avant de remplacer l’édition publiée.")


def _write_edition(folder, name, raw, metadata):
    manifest = json.dumps(metadata, separators=(",", ":")).encode("ascii")
    # Remplacer chaque fichier d’un seul coup et annoncer la version en dernier.
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        for filename, content in ((name, raw), ("manifest.json", manifest)):
            path = Path(tmp) / filename
            path.write_bytes(content)
            path.replace(folder / filename)


def publish(output: Path, source: Path = SOURCE, *, expanded=True, rebuild=False, check_sources=False) -> None:
    with source.open("rb") as stream:
        raw = stream.read(MAX_BYTES + 1)
    metadata = catalog_manifest(raw)
    _check_version(output / ROUTE, metadata)
    if expanded:
        if rebuild or source != SOURCE:
            packed = bank.build(raw)
        else:
            packed = bank.SOURCE.read_bytes()
            bank.validate(packed, raw, check_sources=check_sources)
        packed_metadata = bank.manifest(packed, metadata["version"])
        _check_version(output / bank.ROUTE, packed_metadata)
        legacy = bank.legacy_archive(packed)
        bank.validate(legacy, raw, legacy=True)
        old_metadata = bank.manifest(legacy, metadata["version"], schema=2)
        _check_version(output / bank.LEGACY_ROUTE, old_metadata)
        _write_edition(output / bank.LEGACY_ROUTE, "catalog.zip", legacy, old_metadata)
        _write_edition(output / bank.ROUTE, "catalog.zip", packed, packed_metadata)
        if rebuild and source == SOURCE:
            bank.SOURCE.write_bytes(packed)
    _write_edition(output / ROUTE, "catalog.json", raw, metadata)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dossier", type=Path, help="Racine du site, par exemple build/mdm")
    parser.add_argument("--source", type=Path, default=SOURCE, help="Catalogue JSON à publier")
    parser.add_argument("--rebuild", action="store_true", help="Régénérer les séries et l’archive de l’APK")
    parser.add_argument("--check-sources", action="store_true", help="Comparer les séries aux générateurs")
    args = parser.parse_args()
    try:
        publish(args.dossier, args.source, rebuild=args.rebuild, check_sources=args.check_sources)
        for grade in bank.GRADES:
            print(f"{grade} · {bank.PER_GRADE} exercices répartis sur sept matières")
    except (ValueError, OSError, RecursionError) as error:
        parser.error(str(error))
