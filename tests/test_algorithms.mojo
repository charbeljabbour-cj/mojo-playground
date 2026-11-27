"""Check boundary cases and known results for the starter algorithms."""

from algorithms import fibonacci, sum_squares
from std.testing import assert_equal


def main() raises:
    assert_equal(fibonacci(0), 0)
    assert_equal(fibonacci(1), 1)
    assert_equal(fibonacci(2), 1)
    assert_equal(fibonacci(10), 55)
    assert_equal(fibonacci(20), 6765)
    assert_equal(sum_squares(0), 0)
    assert_equal(sum_squares(1), 0)
    assert_equal(sum_squares(2), 1)
    assert_equal(sum_squares(10), 285)
    # Compare against the closed-form result for a range of inputs.
    for count in range(1, 50):
        assert_equal(
            sum_squares(count), count * (count - 1) * (2 * count - 1) // 6
        )
    print("All algorithm checks passed.")
