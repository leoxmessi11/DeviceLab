#!/usr/bin/env python3
"""Tests of the report maker: it must never make a result look better than the result file says."""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_report as M  # noqa: E402

FULL = {"area": "A", "check": "c", "status": "PASS", "evidence": "website received GET /x", "what_was_tested": "A: c", "environment": "Chrome",
        "method": "WebDriver", "evidence_location": "file.json", "limitations": "", "independently_verified": "yes: website record"}


class Rules(unittest.TestCase):
    def test_each_of_the_five_results_is_kept_as_it_is(self):
        for status in M.STATUSES:
            self.assertEqual(M.normalise(dict(FULL, status=status, limitations="x"), "f")["status"], status)

    def test_an_unknown_result_word_counts_as_fail_never_as_pass(self):
        for word in ["PLATFORM LIMITATION", "NOT APPLICABLE", "OK", "pass", "", "SKIPPED"]:
            result = M.normalise(dict(FULL, status=word), "f")
            self.assertEqual(result["status"], "FAIL", word)
            self.assertIn("Unknown result word", result["evidence"])

    def test_missing_fields_are_reported_not_filled_with_nice_words(self):
        result = M.normalise({"area": "A", "check": "c", "status": "BLOCKED", "evidence": "no key"}, "old.json")
        self.assertEqual(result["status"], "BLOCKED")
        self.assertEqual(result["environment"], "not recorded")
        self.assertEqual(result["independently_verified"], "not recorded")
        self.assertIn("environment", result["missing_fields"])

    def test_a_pass_may_have_empty_limitations_but_others_may_not(self):
        self.assertEqual(M.normalise(FULL, "f")["missing_fields"], [])
        self.assertIn("limitations", M.normalise(dict(FULL, status="PARTLY"), "f")["missing_fields"])

    def test_totals_and_page(self):
        folder = tempfile.mkdtemp()
        checks = [FULL, dict(FULL, status="PARTLY", check="p", limitations="no status code", independently_verified="no"),
                  dict(FULL, status="BLOCKED", check="b", limitations="no key", independently_verified="no"),
                  dict(FULL, status="NOT TESTED", check="n", limitations="no phone", independently_verified="no: nothing was tested"),
                  dict(FULL, status="FAIL", check="f", limitations="broke | here", independently_verified="no"),
                  dict(FULL, status="PLATFORM LIMITATION", check="old")]
        with open(os.path.join(folder, "one.json"), "w") as out:
            json.dump({"checks": checks}, out)
        with open(os.path.join(folder, "other.json"), "w") as out:
            json.dump({"something": "else"}, out)
        results, sources = M.load(folder)
        self.assertEqual(sources, [("one.json", 6)])
        self.assertEqual(M.count(results), {"PASS": 1, "PARTLY": 1, "BLOCKED": 1, "FAIL": 2, "NOT TESTED": 1})
        page = M.render(results, sources)
        self.assertIn("| PASS | 1 |", page)
        self.assertIn("| FAIL | 2 |", page)
        self.assertIn("## NOT TESTED (1)", page)
        self.assertIn("broke \\| here", page)
        self.assertIn("Of the 1 PASS results, 1 were confirmed", page)
        for heading in ["Browser / device", "How it was tested", "Where the evidence is", "Limitations", "Independently verified"]:
            self.assertIn(heading, page)


if __name__ == "__main__":
    unittest.main(verbosity=1)
