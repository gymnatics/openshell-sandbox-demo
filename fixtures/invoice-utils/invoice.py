"""Tiny invoice helpers used by the OpenShell sandbox demo."""

from decimal import Decimal


def line_total(unit_price, quantity):
    """Return unit_price * quantity as a Decimal rounded to cents."""
    # BUG: float arithmetic and int() truncate instead of rounding half up.
    return Decimal(int(float(unit_price) * quantity * 100)) / 100


def invoice_total(lines, tax_rate="0.10"):
    """Sum (unit_price, quantity) lines and add tax, rounded to cents."""
    subtotal = sum((line_total(p, q) for p, q in lines), Decimal("0"))
    return (subtotal * (Decimal("1") + Decimal(tax_rate))).quantize(Decimal("0.01"))
