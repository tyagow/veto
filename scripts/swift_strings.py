"""Reads the string literals of a Swift file. No dependencies. Used by check-english.py."""
import re
from dataclasses import dataclass, field


@dataclass
class Literal:
    start: int          # offset of the first quote (or #)
    end: int            # offset after the last quote (or #)
    line: int
    multiline: bool
    raw: bool
    pieces: list        # str, or (start, end) of the code of an interpolation, without \( and )
    parent: object = None
    children: list = field(default_factory=list)

    @property
    def key(self):
        """The Portuguese text as the table has it: {1}, {2} in the place of each interpolation."""
        text, n = "", 0
        for piece in self.pieces:
            if isinstance(piece, str):
                text += piece
            else:
                n += 1
                text += "{%d}" % n
        return text


ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}
OPEN = re.compile(r'(#*)("""|")')


def literals(source):
    found = []
    _code(source, 0, None, None, found)
    return sorted(found, key=lambda x: x.start)


def _code(s, i, until, parent, found):
    """Walks code from i. With until=')', stops at the parenthesis that closes an interpolation."""
    depth, size = 0, len(s)
    while i < size:
        c = s[i]
        if c == "/" and s.startswith("//", i):
            i = s.find("\n", i)
            if i < 0:
                return size
        elif c == "/" and s.startswith("/*", i):
            level, i = 1, i + 2
            while level and i < size:
                if s.startswith("/*", i): level, i = level + 1, i + 2
                elif s.startswith("*/", i): level, i = level - 1, i + 2
                else: i += 1
        elif c == '"' or (c == "#" and OPEN.match(s, i)):
            i = _literal(s, i, parent, found)
        elif c == "#" and s.startswith("#/", i):
            i = s.index("/#", i + 2) + 2
        elif c == "/" and _regex_starts(s, i):
            i = _regex_end(s, i)
        elif c == "(":
            depth, i = depth + 1, i + 1
        elif c == ")":
            if until and depth == 0:
                return i
            depth, i = depth - 1, i + 1
        else:
            i += 1
    return i


def _regex_starts(s, i):
    """/pattern/ only where a value may start, never a division."""
    if i + 1 >= len(s) or s[i + 1] in " \t\n/*=":
        return False
    before = s[:i][-80:].rstrip(" ")
    if not before or before[-1] not in "(,=:[{\n?!&|" and not re.search(r"\b(return|try|in|of|where)$", before):
        return False
    return _regex_end(s, i) > i + 1


def _regex_end(s, i):
    j, inside = i + 1, False
    while j < len(s) and s[j] != "\n":
        if s[j] == "\\": j += 2; continue
        if s[j] == "[": inside = True
        elif s[j] == "]": inside = False
        elif s[j] == "/" and not inside: return j + 1
        j += 1
    return i + 1


def _literal(s, i, parent, found):
    match = OPEN.match(s, i)
    hashes, quotes = match.group(1), match.group(2)
    close, slash = quotes + hashes, "\\" + hashes
    lit = Literal(i, 0, s.count("\n", 0, i) + 1, len(quotes) == 3, bool(hashes), [], parent)
    found.append(lit)
    if parent: parent.children.append(lit)
    j, text = match.end(), ""
    while True:
        if j >= len(s): raise ValueError("string without an end, line %d" % lit.line)
        if s.startswith(close, j):
            break
        if s.startswith(slash, j):
            k = j + len(slash)
            c = s[k]
            if c == "(":
                end = _code(s, k + 1, ")", lit, found)
                lit.pieces += [text, (k + 1, end)]
                text, j = "", end + 1
            elif c == "u":
                stop = s.index("}", k)
                text += chr(int(s[k + 2:stop], 16)); j = stop + 1
            elif lit.multiline and re.match(r"[ \t]*\n", s[k:k + 40]):
                text += "\x01"; j = s.index("\n", k) + 1          # a line that goes on: joined below
            else:
                text += ESCAPES[c]; j = k + 1
            continue
        if s[j] == "\n" and not lit.multiline: raise ValueError("string without an end, line %d" % lit.line)
        text += "\x02" if s[j] == "\n" and lit.multiline else s[j]; j += 1
    lit.pieces.append(text)
    lit.end = j + len(close)
    if lit.multiline: _dedent(s, lit, j)
    lit.pieces = [p for p in lit.pieces if p != ""]
    return lit.end


def _dedent(s, lit, close):
    indent = s[s.rfind("\n", 0, close) + 1:close]
    assert indent.strip() == "", "closing quotes with text before, line %d" % lit.line
    first = True
    for n, piece in enumerate(lit.pieces):
        if not isinstance(piece, str): first = False; continue
        piece = piece.replace("\x02" + indent, "\x02").replace("\x01" + indent, "\x01")
        if first: piece = re.sub(r"^[ \t]*\x02", "", piece, count=1); piece = piece[len(indent):] if piece.startswith(indent) else piece; first = False
        lit.pieces[n] = piece
    if isinstance(lit.pieces[-1], str) and lit.pieces[-1].endswith("\x02"): lit.pieces[-1] = lit.pieces[-1][:-1]
    lit.pieces = [p.replace("\x02", "\n").replace("\x01", "") if isinstance(p, str) else p for p in lit.pieces]
