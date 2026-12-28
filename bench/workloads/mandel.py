def mandel(size):
    total = 0
    for py in range(size):
        for px in range(size):
            cx = 3.0 * px / size - 2.0
            cy = 2.0 * py / size - 1.0
            x = 0.0
            y = 0.0
            i = 0
            while i < 200 and x * x + y * y <= 4.0:
                nx = x * x - y * y + cx
                y = 2.0 * x * y + cy
                x = nx
                i += 1
            total += i
    return total

print(mandel(400))
