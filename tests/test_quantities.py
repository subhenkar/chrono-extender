"""Unit tests for Kubernetes GPU quantity parsing."""

from pathlib import Path
import sys
import unittest

APP_DIR = str(Path(__file__).resolve().parents[1] / "app")
if APP_DIR not in sys.path:
    sys.path.insert(0, APP_DIR)

from chrono.quantities import QuantityError, parse_gpu_quantity


class TestQuantities(unittest.TestCase):
    def test_valid_integers(self) -> None:
        self.assertEqual(parse_gpu_quantity(0), 0)
        self.assertEqual(parse_gpu_quantity(1), 1)
        self.assertEqual(parse_gpu_quantity(4), 4)

    def test_valid_digit_strings(self) -> None:
        self.assertEqual(parse_gpu_quantity("0"), 0)
        self.assertEqual(parse_gpu_quantity("1"), 1)
        self.assertEqual(parse_gpu_quantity("4"), 4)
        self.assertEqual(parse_gpu_quantity("16"), 16)

    def test_reject_negative_values(self) -> None:
        for bad in (-1, -100, "-1", "-0"):
            with self.assertRaises(QuantityError):
                parse_gpu_quantity(bad)

    def test_reject_fractional_and_millicore_strings(self) -> None:
        for bad in ("0.5", "1.0", "500m", "1000m", "1e2", "+1"):
            with self.assertRaises(QuantityError):
                parse_gpu_quantity(bad)

    def test_reject_booleans(self) -> None:
        for bad in (True, False):
            with self.assertRaises(QuantityError):
                parse_gpu_quantity(bad)

    def test_reject_empty_and_invalid_strings(self) -> None:
        for bad in ("", " ", " 1", "1 ", "abc", "1Gi", "²"):
            with self.assertRaises(QuantityError):
                parse_gpu_quantity(bad)

    def test_reject_floats_and_non_scalar_types(self) -> None:
        for bad in (1.0, 0.5, 0.0, None, [], {}):
            with self.assertRaises(QuantityError):
                parse_gpu_quantity(bad)


if __name__ == "__main__":
    unittest.main()
