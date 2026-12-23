#!/usr/bin/env python3
"""Every text of the settings window has a translation, and no translation is left over."""
import ast
import pathlib
import re

app = pathlib.Path(__file__).parent.parent / "App"
tree = ast.parse((app / "mouse-fixed").read_text())
texts = {
    node.args[0].value for node in ast.walk(tree)
    if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "_"
}
for file in (app / "po").glob("*.po"):
    translated = set(re.findall(r'^msgid "(.+)"$', file.read_text(), re.M))
    assert texts == translated, f"{file.name}: {texts ^ translated}"
    print(file.name, len(texts), "texts")
