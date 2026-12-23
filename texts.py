#!/usr/bin/env python3
"""Находит русские надписи без английской пары. Каждая должна стоять в tr("по-русски", "in English").
Не надписи (слова, по которым ищем чужие файлы, буквы раскладки, служебный вывод) помечаются в той же строке: // не надпись"""
import glob, re, sys

CYR = re.compile("[А-Яа-яЁё]")


def literals(s):
    i, n = 0, len(s)

    def string(i):
        h = 0
        while s[i] == "#":
            h += 1
            i += 1
        q = '"""' if s.startswith('"""', i) else '"'
        i += len(q)
        esc, end = "\\" + "#" * h, q + "#" * h
        while not s.startswith(end, i):
            if s.startswith(esc + "(", i):
                i = paren(i + len(esc) + 1)
            elif s[i] == "\\" and h == 0:
                i += 2
            else:
                i += 1
        return i + len(end)

    def paren(i):
        d = 1
        while d:
            if s[i] == '"':
                i = string(i)
                continue
            d += {"(": 1, ")": -1}.get(s[i], 0)
            i += 1
        return i

    while i < n:
        if s.startswith("//", i):
            i = s.find("\n", i)
            if i < 0:
                return
        elif s[i] == '"' or re.match(r'#+"', s[i:i + 4]):
            j = string(i)
            yield i, j
            i = j
        else:
            i += 1


bad = 0
for f in sorted(glob.glob("Sources/ShmygCore/*.swift") + glob.glob("Sources/Shmyg/*.swift")):
    if "Check" in f:
        continue
    s = open(f, encoding="utf-8").read()
    for a, b in literals(s):
        line = s[s.rfind("\n", 0, a) + 1:s.find("\n", b)]
        if not CYR.search(s[a:b]) or s[:a].endswith("tr(") or "// не надпись" in line:
            continue
        bad += 1
        print(f"{f}:{s.count(chr(10), 0, a) + 1}: нет перевода: {s[a:b]}")
sys.exit(1 if bad else 0)
