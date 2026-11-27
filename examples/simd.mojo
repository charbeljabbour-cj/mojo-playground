"""Apply one operation to four CPU values with a SIMD vector."""


def main():
    var left = SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0)
    var right = SIMD[DType.float32, 4](10.0, 20.0, 30.0, 40.0)
    print("Left:", left)
    print("Right:", right)
    print("Elementwise sum:", left + right)
    print("Elementwise product:", left * right)
