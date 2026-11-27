"""Small CPU algorithms to experiment with and test."""


def fibonacci(n: Int) -> Int:
    """Return the nth Fibonacci number; n must be nonnegative and fit Int."""
    var previous = 0
    var current = 1
    for _ in range(n):
        var next_value = previous + current
        previous = current
        current = next_value
    return previous


def sum_squares(count: Int) -> Int:
    """Sum the squares of integers in range(count); count must be nonnegative.
    """
    var total = 0
    for value in range(count):
        total += value * value
    return total
