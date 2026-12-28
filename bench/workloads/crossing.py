def mid(a, b):
    c = a * b + 3
    d = c ^ a
    if d > b:
        d = d - b
    return d + c

def crossing(n):
    s = 0
    for i in range(n):
        s = mid(s & 1023, i)
    return s

print(crossing(10000000))
