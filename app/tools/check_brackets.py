"""Quick structural check of Dart files (brackets, strings, ${} interpolation) - no Dart SDK needed.
    python tools/check_brackets.py"""
import sys
from pathlib import Path

PAIRS = {")": "(", "]": "[", "}": "{"}


def check(src: str):
    stack, modes, i, n, line = [], [], 0, len(src), 1
    while i < n:
        c = src[i]
        if c == "\n":
            line += 1
        top = modes[-1] if modes else None
        if top and top[0] == "str":
            _, q, triple, raw = top
            if not raw and c == "\\":
                i += 2
                continue
            if not raw and c == "$" and i + 1 < n and src[i + 1] == "{":
                modes.append(("code",))
                stack.append(("${", line))
                i += 2
                continue
            if (triple and src.startswith(q * 3, i)) or (not triple and c == q):
                modes.pop()
                i += 3 if triple else 1
                continue
            if not triple and c == "\n":
                return f"newline inside string, line {line}"
            i += 1
            continue
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
            continue
        if src.startswith("/*", i):
            j = src.find("*/", i)
            line += src[i:j].count("\n")
            i = j + 2
            continue
        raw = False
        if c == "r" and i + 1 < n and src[i + 1] in "'\"" and (i == 0 or not (src[i - 1].isalnum() or src[i - 1] == "_")):
            raw, i, c = True, i + 1, src[i + 1]
        if c in "'\"":
            triple = src.startswith(c * 3, i)
            modes.append(("str", c, triple, raw))
            i += 3 if triple else 1
            continue
        if c in "([{":
            stack.append((c, line))
        elif c in ")]}":
            if not stack:
                return f"unmatched {c} line {line}"
            o, l = stack.pop()
            if o == "${":
                if c != "}":
                    return f"interpolation from line {l} closed by {c} line {line}"
                modes.pop()
            elif o != PAIRS[c]:
                return f"{o} from line {l} closed by {c} line {line}"
        i += 1
    if stack:
        return f"unclosed {stack[-1]}"
    if modes:
        return f"unclosed string {modes[-1]}"
    return None


root = Path(__file__).resolve().parent.parent
bad = [(f, r) for f in sorted(root.glob("lib/**/*.dart")) + sorted(root.glob("test/**/*.dart")) if (r := check(f.read_text()))]
for f, r in bad:
    print(f.relative_to(root), r)
print("brackets OK" if not bad else f"{len(bad)} file(s) with problems")
sys.exit(1 if bad else 0)
