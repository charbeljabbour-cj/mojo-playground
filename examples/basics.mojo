"""Explore typed variables, lists, loops, and module imports."""

from algorithms import fibonacci, sum_squares


def main():
    var values: List[Int] = [1, 2, 3, 4, 5]
    var total = 0
    for value in values:
        total += value
    print("Sum of 1 through 5:", total)
    print("First 10 Fibonacci numbers:")
    for index in range(10):
        print(index, "->", fibonacci(index))
    print("Sum of squares from 0 through 9:", sum_squares(10))
