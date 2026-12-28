"""Verify the FRB vault. Only Inventario tecnico.md is generated."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]
DEFAULT = Path.home() / "Desktop/Obsidian/FRB/FRB"
INVENTORY = "Inventario tecnico"
CANVAS = "Francesco Redi.canvas"
MARKER = "<!-- FRB - scripts/obsidian.py -->"
SOURCE = re.compile(r"^- `([^`\n]+)`", re.M)
LINK = re.compile(r"\[\[([^#|\]]+)")
SYMBOLS = {
    ".swift": r"(?<!\w)(?:class|struct|actor|enum|protocol|extension|func|typealias)\s+([\w.]+)",
    ".py": r"^\s*(?:class|(?:async )?def)\s+(\w+)",
    ".gs": r"^function\s+(\w+)",
    ".cjs": r"""^test\(['"]([^'"]+)""",
}


def declarations(path, data, blob):
    if path.suffix not in SYMBOLS:
        return
    pattern = re.compile(SYMBOLS[path.suffix])
    for number, line in enumerate(data.decode("utf-8").splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        match = pattern.search(line)
        if match:
            yield f"[{match[1]}]({blob}/{quote(path.relative_to(ROOT).as_posix())}#L{number})"


def inventory(files, references):
    ref = subprocess.check_output(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd=ROOT, text=True).strip()
    if ref == "HEAD":
        ref = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    blob = f"https://github.com/Shin508/FRB/blob/{quote(ref)}"
    lines = ["---", "tags: [frb, frb/codice]", "---", MARKER, "", "# Inventario tecnico", "",
             f"[[Indice]] · {len(files)} file versionati · [[{CANVAS}|Apri la mappa]]", "",
             "Ogni voce rimanda alle note che spiegano la funzione. Espandi il riquadro per cercare tipi, "
             "funzioni e test su GitHub. La firma breve identifica il contenuto locale verificato.", "",
             "> [!info] Generato dal progetto", "> Per aggiornare le descrizioni modifica le note di area. "
             "Questo indice viene ricostruito da `scripts/obsidian.py`.", ""]
    current = None
    for name in sorted(files, key=lambda x: (x.partition("/")[0] if "/" in x else "", x)):
        group = name.partition("/")[0] if "/" in name else "Progetto"
        if group != current:
            lines.extend(["## " + group, ""])
            current = group
        path = ROOT / name
        data = path.read_bytes()
        if b"\0" not in data:
            data = data.replace(b"\r\n", b"\n")
        digest = hashlib.sha256(data).hexdigest()[:12]
        links = " · ".join(f"[[{area}]]" for area in sorted(references[name]))
        lines.extend([f"### {name}", "", f"[Apri file]({path.as_uri()}) · "
                      f"[GitHub]({blob}/{quote(name)}) · `{digest}`", "",
                      links, ""])
        names = list(declarations(path, data, blob))
        if names:
            lines.extend([f"> [!example]- Simboli e test ({len(names)})", "> " + " · ".join(names), ""])
    return "\n".join(lines)


def verify(folder):
    files = set(subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")) - {""}
    notes = {p.stem: p.read_text(encoding="utf-8-sig") for p in folder.glob("*.md") if p.stem != INVENTORY}
    refs = {name: set() for name in files}
    canvas = json.loads((folder / CANVAS).read_text(encoding="utf-8"))
    nodes = {node["id"] for node in canvas["nodes"]}
    errors = []
    for edge in canvas["edges"]:
        if {edge["fromNode"], edge["toNode"]} - nodes:
            errors.append(f"Arco senza destinazione valida {edge['id']}")
    ids = [item["id"] for item in canvas["nodes"] + canvas["edges"]]
    if len(set(ids)) != len(ids):
        errors.append("ID duplicati nel canvas")
    for node in canvas["nodes"]:
        if "file" in node and not (folder.parent / node["file"]).is_file():
            errors.append("File mancante nel canvas " + node["file"])
    for title, body in notes.items():
        section = body.partition("\n## Sorgenti\n")[2].split("\n## ", 1)[0]
        for name in SOURCE.findall(section):
            if name in files:
                refs[name].add(title)
            else:
                errors.append(f"{title} rimanda a un file rimosso o non versionato {name}")
    texts = {**notes, CANVAS: "\n".join(n.get("text", "") for n in canvas["nodes"])}
    for title, body in texts.items():
        for link in LINK.findall(body):
            if link not in texts and link != INVENTORY:
                errors.append(f"{title} rimanda a una nota assente {link}")
    errors.extend("Sorgente senza nota " + name for name in sorted(files) if not refs[name])
    seen, todo = set(), ["Indice"]
    while todo:
        title = todo.pop()
        if title not in seen:
            seen.add(title)
            todo.extend(LINK.findall(texts.get(title, "")))
    errors.extend("Nota isolata " + name for name in sorted(set(texts) - seen))
    if "Indice" not in notes or INVENTORY not in seen:
        errors.append("Indice assente o inventario non collegato")
    if errors:
        raise SystemExit("\n".join(errors))
    print(f"{len(notes) + 1} note, {len(nodes)} nodi, {len(files)} file collegati.")
    return inventory(files, refs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vault", type=Path, default=DEFAULT)
    parser.add_argument("--write", action="store_true", help="Rigenera solo l'inventario tecnico")
    args = parser.parse_args()
    folder = args.vault / "Mappa FRB"
    if not (folder / CANVAS).is_file():
        raise SystemExit(f"Mappa non trovata in {folder}. Specifica --vault.")
    output = folder / (INVENTORY + ".md")
    expected = verify(folder)
    old = output.read_text(encoding="utf-8") if output.exists() else ""
    if old != expected:
        if not args.write:
            raise SystemExit("Inventario da aggiornare. Rivedi le note e usa --write.")
        if output.is_symlink() or (old and MARKER not in old):
            raise SystemExit("Inventario non riconosciuto. Verifica le modifiche locali.")
        output.write_text(expected, encoding="utf-8")
    print("Inventario aggiornato.")


if __name__ == "__main__":
    main()
