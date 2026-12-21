from decimal import Decimal

from invoice import invoice_total, line_total


def test_line_total_rounds_half_up():
    # 3 x 0.335 = 1.005 -> 1.01 (half up), the buggy code truncates to 1.00
    assert line_total("0.335", 3) == Decimal("1.01")


def test_invoice_total_with_tax():
    assert invoice_total([("10.00", 2), ("0.335", 3)]) == Decimal("23.11")
