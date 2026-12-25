#!/usr/bin/env python3
"""Checks the English interface without building the app. Run it from any folder: python3 scripts/check-english.py

1. MISSING: a text inside L("…") that has no English, and a text that looks Portuguese, is outside L("…") and is not in
   scripts/english-exceptions.txt.
2. UNUSED: English that no code asks for, and exceptions that no text needs.
3. WRONG: English that lost or gained an argument {1}, or that two tables give in two ways.
"""
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
from swift_strings import literals

SOURCES = HERE.parent / "Sources"
TABLES = SOURCES / "MiniBoxSharedCore" / "English"
EXCEPTIONS = HERE / "english-exceptions.txt"
WRAPPED = re.compile(r"\b(?:L|inEachLanguage)\(\s*$")
USE = re.compile(r'\s*,\s*use:\s*"(\w+)"')
ACCENT = re.compile(r"[ãõáéíóúâêôàçÃÕÁÉÍÓÚÂÊÔÀÇ]")
# Words of Portuguese that are not also words of English or of code.
WORD = re.compile(r"(?<![\w.\-])(o|os|um|uma|uns|umas|da|dos|das|em|na|nos|nas|para|pra|por|pelo|pela|com|sem|que|ou|se|seu|sua|mais|menos|ao|aos|foi|este|esta|esse|essa|isso|isto|"
                  r"aqui|agora|tudo|nada|ver|abrir|fechar|parar|voltar|copiar|copiado|colar|salvar|salvo|apagar|excluir|cancelar|escolher|escolha|escreva|tente|confira|ajustes|"
                  r"texto|textos|tela|janela|conversa|conversas|leitura|resposta|respostas|pergunta|perguntar|perguntas|ouvir|ouvindo|falar|ler|lendo|lido|editar|criar|adicionar|"
                  r"remover|enviar|enviado|pronto|hoje|ontem|amanha|dias|horas|hora|minutos|segundos|semanas|meses|linha|linhas|trecho|trechos|fonte|fontes|frase|frases|modelo|modelos|"
                  r"chave|chaves|arquivo|arquivos|pasta|imagem|imagens|gravando|pausado|carregando|procurar|procurando|buscar|usar|usando|mostrar|ocultar|ligar|desligar|"
                  r"ligado|desligado|novo|nova|todos|todas|outro|outra|outros|nenhum|nenhuma|dados|passo|passos|etapa|etapas|ponto|pontos|item|itens|registro|registros|medida|medidas|"
                  r"resumo|resumir|tarefa|tarefas|prazo|origem|motivo|nome|estilo|voz|letra|painel|tentar|continuar|refazer|desfazer|feito|erro|erros|falhou|indisponível|sair)(?![\w\-])", re.I)
# Names of apps, addresses and browsers, such as com.apple.finder. No one reads them on the screen.
IDENTIFIER = re.compile(r"(?:com|x-apple)[.:][\w.:?\-]+$|Mozilla/|com\.google\.")
# Places that show their text. A text here needs L("…") also when it has no word of the list above.
SHOWN = re.compile(r"(?:\b(?:Text|Button|Label|Toggle|Picker|Menu|Section|TextField|SecureField|NSMenuItem|LabeledContent|SettingsLine|SettingsButton|SettingsChoice|SettingsGroup)\((?:title:\s*)?|"
                   r"\.(?:help|accessibilityLabel|accessibilityHint|accessibilityValue|navigationTitle|confirmationDialog|alert)\(|\b(?:messageText|informativeText|prompt|placeholder|tooltip|toolTip|subtitle|caption|headline) ?[:=] ?|"
                   r"\baccessibilityAction\(named: ?)$")
DECLARATION = re.compile(r"\b(?:func|var|let|case|init|struct|enum|class|extension|actor)\b[ ]*`?([A-Za-z_]\w*)?")


def table_entries():
    """(file, key, english) of each line of the tables."""
    for file in sorted(TABLES.glob("English*.swift")):
        source = file.read_text()
        found = [x for x in literals(source) if x.parent is None]
        for key, english in zip(found, found[1:]):
            if source[key.end:english.start].strip() == ":":
                yield file.name, key.key, english.key


def plain(literal):
    return "".join(x if isinstance(x, str) else " " for x in literal.pieces)


def looks_portuguese(text):
    return bool(ACCENT.search(text) or WORD.search(text))


def owner(source, position):
    """The names around a text, from the inside out: the nearest declarations that contain it by indentation."""
    start = source.rfind("\n", 0, position) + 1
    lines = source[:start].split("\n")
    line = source[start:position]
    names, depth = [], len(line) - len(line.lstrip())
    names += [m[1] or "init" for m in DECLARATION.finditer(line)][::-1]
    for earlier in reversed(lines):
        code = earlier.strip()
        if not code or code.startswith("//"):
            continue
        indent = len(earlier) - len(earlier.lstrip())
        if indent < depth:
            depth = indent
            names += [m[1] or "init" for m in DECLARATION.finditer(earlier)][::-1]
        if depth == 0:
            break
    return names


def exceptions():
    """`path | name or "text" | reason`. A path may end in /. `*` is the whole file."""
    rows = []
    for number, line in enumerate(EXCEPTIONS.read_text().split("\n"), 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = [x.strip() for x in line.split(" | ")]
        if len(parts) != 3 or not parts[2]:
            sys.exit(f"{EXCEPTIONS.name}:{number}: write `path | name or \"text\" | reason`")
        rows.append((number, *parts))
    return rows


def main():
    wanted, loose, shown = {}, [], 0
    for file in sorted(SOURCES.rglob("*.swift")):
        if TABLES in file.parents:
            continue
        source, name = file.read_text(), str(file.relative_to(SOURCES))
        for literal in literals(source):
            if WRAPPED.search(source, max(0, literal.start - 40), literal.start):
                use = USE.match(source, literal.end)
                wanted.setdefault((literal.key, use[1] if use else None), []).append(f"{name}:{literal.line}")
                shown += 1
            elif re.search(r"[^\W\d_]{2}", plain(literal)) and not IDENTIFIER.match(plain(literal)) and (
                    looks_portuguese(plain(literal)) or SHOWN.search(source, max(0, literal.start - 60), literal.start)):
                loose.append((name, literal, source))

    tables, wrong = {}, []
    for file, key, english in table_entries():
        if key in tables:
            wrong.append(f"{file}: two times in the tables: {key!r}")
        tables[key] = english
        text = re.sub(r"#\w+$", "", key)
        if sorted(set(re.findall(r"\{\d+\}", text))) != sorted(set(re.findall(r"\{\d+\}", english))):
            wrong.append(f"{file}: not the same arguments: {key!r} -> {english!r}")
        if not english.strip():
            wrong.append(f"{file}: empty: {key!r}")

    missing, used = [], set()
    for (key, use), places in wanted.items():
        full = f"{key}#{use}" if use else key
        if full in tables:
            used.add(full)
        elif use and key in tables:
            used.add(key)
        else:
            missing.append(f"{places[0]}: no English: {full!r}")

    rows, needed, kept = exceptions(), set(), 0
    for name, literal, source in loose:
        names, text = None, plain(literal)
        for number, path, what, _ in rows:
            if not (name == path or path.endswith("/") and name.startswith(path)):
                continue
            if what.startswith('"'):
                hit = what[1:-1] == literal.key.replace("\n", "\\n")
            elif what == "*":
                hit = True
            else:
                names = names if names is not None else owner(source, literal.start)
                hit = what in names
            if hit:
                needed.add(number)
                kept += 1
                break
        else:
            missing.append(f"{name}:{literal.line}: outside L(): {literal.key[:110]!r} [{' < '.join(owner(source, literal.start)[:4])}]")

    unused = [f"tables: no code uses {key!r}" for key in tables if key not in used]
    unused += [f"{EXCEPTIONS.name}:{number}: no text needs {path} | {what}" for number, path, what, _ in rows if number not in needed]
    for title, found in (("MISSING", missing), ("UNUSED", unused), ("WRONG", wrong)):
        for line in found:
            print(title, line)
    print(f"{shown} places show {len(wanted)} texts. {len(tables)} have English. {kept} other texts in Portuguese are exceptions, in {len(rows)} rows.")
    print(f"missing {len(missing)}, unused {len(unused)}, wrong {len(wrong)}")
    return 1 if missing or unused or wrong else 0


if __name__ == "__main__":
    sys.exit(main())
