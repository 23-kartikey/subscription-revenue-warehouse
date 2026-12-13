from __future__ import annotations

import csv
import json
import tempfile
import unittest
from pathlib import Path

from warehouse_etl.generate_data import generate_dataset


class GenerateDatasetTests(unittest.TestCase):
    def _read_csv(self, path: Path) -> list[dict[str, str]]:
        with path.open(newline="", encoding="utf-8") as handle:
            return list(csv.DictReader(handle))

    def test_generator_creates_expected_files_and_counts(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory)
            counts = generate_dataset(output, customer_count=40, seed=7, data_end_date="2025-12-31")

            self.assertEqual(counts["customers"], 40)
            self.assertEqual(counts["plans"], 6)
            self.assertEqual(counts["subscriptions"], 32)
            self.assertGreater(counts["subscription_events"], counts["subscriptions"])
            self.assertGreater(counts["invoices"], 0)

            for filename in [
                "customers.csv",
                "plans.csv",
                "subscriptions.csv",
                "subscription_events.csv",
                "invoices.csv",
                "manifest.json",
            ]:
                self.assertTrue((output / filename).is_file(), filename)

            manifest = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["data_end_date"], "2025-12-31")
            self.assertEqual(manifest["row_counts"], counts)

    def test_generated_relationships_are_valid(self) -> None:
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory)
            generate_dataset(output, customer_count=60, seed=19)

            customers = self._read_csv(output / "customers.csv")
            plans = self._read_csv(output / "plans.csv")
            subscriptions = self._read_csv(output / "subscriptions.csv")
            events = self._read_csv(output / "subscription_events.csv")
            invoices = self._read_csv(output / "invoices.csv")

            customer_ids = {row["customer_id"] for row in customers}
            plan_ids = {row["plan_id"] for row in plans}
            subscription_ids = {row["subscription_id"] for row in subscriptions}

            self.assertTrue(all(row["customer_id"] in customer_ids for row in subscriptions))
            self.assertTrue(all(row["subscription_id"] in subscription_ids for row in events))
            self.assertTrue(all(row["customer_id"] in customer_ids for row in events))
            self.assertTrue(all(row["new_plan_id"] in plan_ids for row in events if row["new_plan_id"]))
            self.assertTrue(all(row["old_plan_id"] in plan_ids for row in events if row["old_plan_id"]))
            self.assertTrue(all(row["subscription_id"] in subscription_ids for row in invoices))
            self.assertTrue(all(row["plan_id"] in plan_ids for row in invoices))
            self.assertTrue(all(float(row["amount"]) >= 0 for row in invoices))

    def test_same_seed_produces_identical_source_files(self) -> None:
        with tempfile.TemporaryDirectory() as first, tempfile.TemporaryDirectory() as second:
            first_path, second_path = Path(first), Path(second)
            generate_dataset(first_path, customer_count=25, seed=123)
            generate_dataset(second_path, customer_count=25, seed=123)

            for filename in [
                "customers.csv",
                "plans.csv",
                "subscriptions.csv",
                "subscription_events.csv",
                "invoices.csv",
                "manifest.json",
            ]:
                self.assertEqual(
                    (first_path / filename).read_bytes(),
                    (second_path / filename).read_bytes(),
                    filename,
                )


if __name__ == "__main__":
    unittest.main()
