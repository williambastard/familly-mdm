import io
import re
import unittest
import zipfile
from fractions import Fraction

import exercise_bank as bank
import publish_exercises as exercises
from lessons import equations, french


class ExerciseBankTest(unittest.TestCase):
    def test_published_rows_match_the_generators_and_are_distinct_within_a_grade(self):
        catalog = exercises.SOURCE.read_bytes()
        packed = bank.SOURCE.read_bytes()
        bank.validate(packed, catalog, check_sources=True)
        written, stories, old = set(), set(), set()
        with zipfile.ZipFile(io.BytesIO(packed)) as archive:
            for grade in ("CM2", "6e", "CE2", "CM1", "5e", "4e"):
                prompts = set()
                for subject in bank.SUBJECTS:
                    rows = archive.read(f"{grade}/{subject}.tsv").decode().splitlines()
                    self.assertEqual(len(rows), 5 if subject == "reading" else 2600)
                    for row in rows:
                        fields = row.split("\t")
                        prompt = bank._key(fields[0])
                        prompts.add(prompt)
                        if subject in bank.WRITTEN:
                            written.add(prompt)
                        elif subject == "reading":
                            stories.add(fields[-1])
                        else:
                            old.add(prompt)
                        if subject in (*bank.WRITTEN, "reading", "maths"):
                            column = 2 if subject in bank.WRITTEN else 5
                            self.assertNotEqual(fields[column], fields[column + 1])
                self.assertEqual(len(prompts), 20805)
        self.assertEqual(len(written - old), 31200)
        self.assertEqual(len(stories), 30)

    def test_equations_balance_when_replacing_x(self):
        # Independent arithmetic check of the displayed expressions, without eval.
        def side(expression, x):
            parts = expression.replace("−", "-").replace("X", x).split()
            result = Fraction(parts[0])
            for op, number in zip(parts[1::2], parts[2::2]):
                value = Fraction(number)
                result = {"+": result + value, "-": result - value, "×": result * value,
                          "÷": result / value if value else None}[op]
            return result
        for grade in bank.GRADES:
            for prompt, answer, tip, memory in equations.exercises(grade):
                left, right = prompt.removeprefix("Trouve X dans ").removesuffix(".").split(" = ")
                self.assertEqual(side(left, answer), side(right, answer), prompt)
                self.assertNotEqual(side(left, "9999"), side(right, "9999"), prompt)
        self.assertEqual(dict((q, a) for q, a, *_ in equations.exercises("CE2"))["Trouve X dans X + 3 = 4."], "1")

    def test_french_accents_agreement_tenses_and_missing_letters(self):
        questions = {}
        for grade in bank.GRADES:
            rows = list(french.exercises(grade))
            for q, a, tip, memory in rows:
                self.assertTrue(tip and memory)
                questions[q] = a
            for q, a, *_ in french._spelling(french.GRADES.index(grade)):
                mask = q.split("« ")[1].split(" »")[0]
                self.assertRegex(a, "^" + re.escape(mask).replace("_", ".") + "$")
        for question, answer in (
            ("Conjugaison · passé composé de « faire ». J’___ un gâteau.", "ai fait"),
            ("Conjugaison · imparfait de « voir ». Nous ___ un chien.", "voyions"),
            ("Conjugaison · subjonctif présent de « prendre ». Il faut qu’ils ___ la parole.", "prennent"),
            ("Orthographe · a / à ? Le garçon ___ un plan.", "a"),
            ("Accord · Écris la bonne forme de « blanc ». La trousse semble ___.", "blanche"),
            ("Grammaire · « Les petites princesses regardent le ciel. » Quel pronom personnel remplace le groupe sujet ?", "elles"),
        ):
            self.assertEqual(questions[question], answer)
        self.assertIn("vitraux originaux", questions.values())

    def test_invalid_or_duplicate_exercises_cannot_be_published(self):
        with zipfile.ZipFile(bank.SOURCE) as archive:
            rows = archive.read("CM2/geography.tsv").decode().splitlines(keepends=True)
            written = archive.read("CM2/equations.tsv").decode().splitlines(keepends=True)
        for invalid in (
            rows[:2], rows[:-1] + [rows[0].upper()],
            ["Choisis\tA\tB\tC\ta\n"] + rows[1:],
            ["Question\tBon\tUn\tDeux\n"] + rows[1:],
            ["Q\tBon\tUn\tDeux\t\u202eTrois\n"] + rows[1:],
        ):
            with self.assertRaises(ValueError):
                bank.validate_sheet("".join(invalid).encode(), "test", set())
        for invalid in ("Question\t1\t\tMémo\n", "Question\tx\tAstuce\tMémo\n"):
            with self.assertRaises(ValueError):
                bank.validate_sheet((invalid + "".join(written[1:])).encode(), "equations.tsv", set())

    def test_archive_requires_matching_json_and_all_54_sheets(self):
        raw = exercises.SOURCE.read_bytes()
        with self.assertRaises(ValueError):
            bank.validate(bank.SOURCE.read_bytes(), raw + b" ")
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("catalog.json", raw)
        with self.assertRaises(ValueError):
            bank.validate(buffer.getvalue(), raw)
