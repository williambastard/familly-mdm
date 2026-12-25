import io
import unittest
import zipfile

import exercise_bank as bank
import publish_exercises as exercises


class ExerciseBankTest(unittest.TestCase):
    def test_published_rows_match_the_generators_and_are_distinct_within_a_grade(self):
        catalog = exercises.SOURCE.read_bytes()
        packed = bank.SOURCE.read_bytes()
        bank.validate(packed, catalog, check_sources=True)
        with zipfile.ZipFile(io.BytesIO(packed)) as archive:
            for grade in ("CM2", "6e", "CE2", "CM1", "5e", "4e"):
                prompts = set()
                for subject in sorted(exercises.SUBJECTS):
                    rows = archive.read(f"{grade}/{subject}.tsv").decode().splitlines()
                    self.assertEqual(len(rows), 2600)
                    prompts.update(row.partition("\t")[0] for row in rows)
                self.assertEqual(len(prompts), 15600)

    def test_invalid_or_duplicate_exercises_cannot_be_published(self):
        with zipfile.ZipFile(bank.SOURCE) as archive:
            rows = archive.read("CM2/maths.tsv").decode().splitlines(keepends=True)
        for invalid in (
            rows[:2], rows[:-1] + [rows[0].upper()],
            ["Choisis\tA\tB\tC\ta\n"] + rows[1:],
            ["Question\tBon\tUn\tDeux\n"] + rows[1:],
            ["Q\tBon\tUn\tDeux\t\u202eTrois\n"] + rows[1:],
        ):
            with self.assertRaises(ValueError):
                bank.validate_sheet("".join(invalid).encode(), "test", set())

    def test_archive_requires_matching_json_and_all_36_sheets(self):
        raw = exercises.SOURCE.read_bytes()
        with self.assertRaises(ValueError):
            bank.validate(bank.SOURCE.read_bytes(), raw + b" ")
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("catalog.json", raw)
        with self.assertRaises(ValueError):
            bank.validate(buffer.getvalue(), raw)
