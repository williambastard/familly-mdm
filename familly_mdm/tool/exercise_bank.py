"""Compile les exercices en séries TSV pour le MDM et l’application Android."""

import hashlib
import io
import re
import unicodedata
import zipfile
from pathlib import Path

GRADES = ("CM2", "6e", "CE2", "CM1", "5e", "4e")
LEGACY = ("maths", "geography", "svt", "physics", "history", "english")
WRITTEN = ("french", "equations")
SUBJECTS = LEGACY + WRITTEN + ("reading",)
ROUTE = "exercises/v3"
LEGACY_ROUTE = "exercises/v2"
SOURCE = Path(__file__).resolve().parents[1] / "android/app/src/main/assets/exercises.zip"
MAX_BYTES = 6 * 1024**2
MAX_SHEET = 1536 * 1024
MAX_EXPANDED = 32 * 1024**2
ROWS = 2600
STORIES = 5
PER_GRADE = ROWS * (len(SUBJECTS) - 1) + STORIES


def _key(text):
    return " ".join(unicodedata.normalize("NFKC", text).lower().split())


def validate_sheet(raw, name, prompts, legacy=False):
    subject = Path(name).stem
    count = STORIES if subject == "reading" else ROWS
    written = subject in WRITTEN
    limits = [260, 90] if written else [260, 90, 90, 90, 90]
    if not legacy and (written or subject in ("maths", "reading")):
        limits += [220, 220]
    if subject == "reading":
        limits += [800]
    text = raw.decode("utf-8")
    if not text.endswith("\n") or text.count("\n") != count:
        raise ValueError(f"{name} doit contenir {count} exercices.")
    if re.search(r"[\x00-\x08\x0b-\x1f\x7f-\x9f\u2028\u2029]", text) or any(
        unicodedata.category(c) == "Cf" for c in set(text)
    ):
        raise ValueError(f"Caractère de contrôle dans {name}.")
    for line, row in enumerate(text.splitlines(), 1):
        fields = row.split("\t")
        if (len(fields) != len(limits) or
                any(not s or s.strip() != s or len(s) > limit for s, limit in zip(fields, limits))
                or not written and len({_key(s) for s in fields[1:5]}) != 4
                or subject == "equations" and not re.fullmatch(r"-?[0-9]{1,8}", fields[1])):
            raise ValueError(f"Choix ou énoncé invalide dans {name} à la ligne {line} — {row}")
        key = _key(fields[0])
        if key in prompts:
            raise ValueError(f"Question répétée dans {name} à la ligne {line} — {fields[0]}")
        prompts.add(key)


def _sheets():
    # Verification of downloaded editions needs no generators or network.
    from lessons import maths, geography, svt, physics, history, english, french, equations, reading
    sources = (maths, geography, svt, physics, history, english, french, equations, reading)
    for grade in GRADES:
        for key, module in zip(SUBJECTS, sources):
            if key in LEGACY:
                items = maths.exercises(grade, guided=True) if key == "maths" else module.exercises(grade)
                rows = ((q, answer, *other, *help_pair) for q, answer, other, *help_pair in items)
            else:
                rows = module.exercises(grade)
            yield f"{grade}/{key}.tsv", "".join("\t".join(row) + "\n" for row in rows).encode("utf-8")


def _pack(catalog, sheets):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        def append(name, raw):
            entry = zipfile.ZipInfo(name)  # fixed timestamp, no host file paths or permissions
            entry.create_system = 3
            archive.writestr(entry, raw, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)

        append("catalog.json", catalog)
        for name, sheet in sheets:
            append(name, sheet)
    return buffer.getvalue()


def build(catalog):
    packed = _pack(catalog, _sheets())
    validate(packed, catalog)
    return packed


def legacy_archive(packed):
    # Older APKs require exactly 36 sheets and five columns. Reuse the validated rows.
    with zipfile.ZipFile(io.BytesIO(packed)) as archive:
        def sheets():
            for grade in GRADES:
                for subject in LEGACY:
                    name = f"{grade}/{subject}.tsv"
                    data = archive.read(name)
                    if subject == "maths":
                        data = b"".join(b"\t".join(row.split(b"\t")[:5]) + b"\n" for row in data.splitlines())
                    yield name, data
        return _pack(archive.read("catalog.json"), sheets())


def validate(packed, catalog, check_sources=False, *, legacy=False):
    if not 0 < len(packed) <= MAX_BYTES:
        raise ValueError("L’archive des exercices dépasse 6 Mio ou est vide.")
    subjects = LEGACY if legacy else SUBJECTS
    limit = 24 * 1024**2 if legacy else MAX_EXPANDED
    names = [f"{grade}/{subject}.tsv" for grade in GRADES for subject in subjects]
    try:
        with zipfile.ZipFile(io.BytesIO(packed)) as archive:
            if archive.namelist() != ["catalog.json", *names] or any(
                item.compress_type != zipfile.ZIP_DEFLATED or item.file_size > MAX_SHEET
                or item.flag_bits & 9 for item in archive.infolist()
            ) or sum(item.file_size for item in archive.infolist()) > limit:
                raise ValueError("Format, taille ou liste des séries incorrecte.")
            if archive.read("catalog.json") != catalog:
                raise ValueError("Le catalogue de l’archive diffère de la version JSON.")
            sources = _sheets() if check_sources else None
            for grade in GRADES:
                prompts = set()
                for subject in subjects:
                    name = f"{grade}/{subject}.tsv"
                    raw = archive.read(name)
                    validate_sheet(raw, name, prompts, legacy)
                    if sources and next(sources) != (name, raw):
                        raise ValueError(f"Série périmée — {name}. Régénérez exercises.zip.")
    except (zipfile.BadZipFile, EOFError) as error:
        raise ValueError("Archive des exercices illisible.") from error


def manifest(packed, version, schema=3):
    return {"schema": schema, "version": version, "sizeBytes": len(packed),
            "sha256": hashlib.sha256(packed).hexdigest()}
