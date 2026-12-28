def loops(n):
    s = 0
    for i in range(n):
        for k in range(1000):
            s = s + (i ^ k) * 3
    return s

print(loops(60000))
