#!/usr/bin/env python3
"""Installs an offline copy of cppreference for lua/cppref.lua.

Downloads the html book, converts every C++ page to plain markdown and writes
pages/**.md plus index.tsv (symbol -> page) below nvim's data directory.
Needs beautifulsoup4 and lxml.

    install_cppreference.py [--source DIR]    DIR is an already extracted book
"""
import argparse
import multiprocessing
import os
import pathlib
import re
import shutil
import tarfile
import tempfile
import textwrap
import urllib.request
import xml.etree.ElementTree as ET

from bs4 import BeautifulSoup, Comment, NavigableString

# pages that share a title with another one and should win the plain name
PREFERRED = {"std::move": "cpp/utility/move.md", "std::swap": "cpp/algorithm/swap.md"}
BOOK = "https://github.com/PeterFeicht/cppreference-doc/releases/download/v20250209/html-book-20250209.tar.xz"
WIDTH = 100

DROP = (
    ".t-navbar, .editsection, .t-example-live-link, script, style, .noprint, #toc, .toc, "
    ".printfooter, #catlinks, .t-plot, img, .t-inherited"
)
INLINE = {
    "a", "b", "i", "span", "code", "tt", "sup", "sub", "small", "strong", "em", "font",
    "u", "s", "abbr", "var", "kbd", "del", "ins", "big", "q", "cite",
}  # fmt: skip
HEADINGS = {"h1": "#", "h2": "##", "h3": "##", "h4": "###", "h5": "####", "h6": "####"}


def collapse(text: str) -> str:
    return re.sub(r"\s+", " ", re.sub("[\ufeff\u200b]", "", text).replace("\xa0", " ")).strip()


def inline(node) -> str:
    return collapse(node.get_text())


def code(node) -> list[str]:
    lines = [line.rstrip() for line in node.get_text().replace("\xa0", " ").split("\n")]
    while lines and not lines[0]:
        lines.pop(0)
    while lines and not lines[-1]:
        lines.pop()
    return lines


def classes(node) -> list[str]:
    return node.get("class") or []


def fenced(lines: list[str], lang: str = "") -> list[str]:
    return ["```" + lang, *lines, "```", ""] if lines else []


def hanging(first: str, body: list[str], indent: str) -> list[str]:
    """Puts `first` in front of the first line of body and indents the rest."""
    while body and not body[-1]:
        body.pop()
    if not body:
        return [first.rstrip(), ""]
    out = [first + body[0]]
    out += [indent + line if line else "" for line in body[1:]]
    return [*out, ""]


def declarations(table) -> list[str]:
    lines: list[str] = []
    for row in table.find_all("tr"):
        kinds = classes(row)
        if "t-dsc-header" in kinds or "t-dcl-header" in kinds or "t-dcl-h" in kinds:
            text = inline(row)
            if text:
                lines.append("// " + text)
        elif "t-dcl" in kinds:
            cells = row.find_all("td", recursive=False)
            if not cells:
                continue
            # line breaks are doubled in the source, and the first line is indented by a space
            body = [line for line in code(cells[0]) if line.strip()]
            if not body:
                continue
            body[0] = body[0].lstrip()
            note = " ".join(filter(None, (inline(cell) for cell in cells[1:])))
            if note:
                body[-1] += "  // " + note
            if lines and not lines[-1].startswith("//"):
                lines.append("")
            lines += body
    return fenced(lines, "cpp")


def described_names(cell) -> str:
    """First cell of a "see also" row: the names, then their (C++NN) marks."""
    groups = cell.find_all(class_="t-lines")
    if not groups:
        return collapse(cell.get_text(" "))
    names = [inline(span) for span in groups[0].find_all("span", recursive=False)]
    marks = [inline(span) for group in groups[1:] for span in group.find_all("span", recursive=False)]
    return " ".join(filter(None, [", ".join(filter(None, names)), *dict.fromkeys(marks)]))


def table_rows(table):
    # direct rows only, a nested table renders itself
    for child in table.find_all(["tr", "tbody", "thead"], recursive=False):
        if child.name == "tr":
            yield child
        else:
            yield from child.find_all("tr", recursive=False)


def table(node, width: int) -> list[str]:
    kinds = classes(node)
    if "t-dcl-begin" in kinds:
        return declarations(node)

    out: list[str] = []
    for row in table_rows(node):
        cells = row.find_all(["td", "th"], recursive=False)
        row_kinds = classes(row)
        if not cells:
            continue

        if "t-par" in row_kinds and len(cells) >= 3:
            name = inline(cells[0])
            out += hanging(name + " - ", blocks(cells[2], width - 4), "    ")
        elif "t-dsc" in row_kinds and len(cells) >= 2:
            out.append(described_names(cells[0]))
            out += ["    " + line if line else "" for line in blocks(cells[1], width - 4)]
        elif "t-rev" in row_kinds and len(cells) >= 2:
            body = blocks(cells[0], width - 4)
            while body and not body[-1]:
                body.pop()
            out += [*body, "    " + inline(cells[1]), ""]
        elif "t-sdsc" in row_kinds:
            texts = [inline(cell) for cell in cells]
            out.append("    " + "  ".join(text for text in texts if text))
        elif len(cells) == 1:
            out += blocks(cells[0], width)
        else:
            texts = [inline(cell) for cell in cells]
            if any(texts):
                out.append(" | ".join(texts))
    return [*out, ""]


def block(node, width: int) -> list[str]:
    name = node.name
    kinds = classes(node)

    if name in HEADINGS:
        text = inline(node)
        return [HEADINGS[name] + " " + text, ""] if text else []
    if name == "p":
        text = inline(node)
        return [*textwrap.wrap(text, width), ""] if text else []
    if name == "pre":
        return fenced(code(node))
    if name == "div" and ("mw-geshi" in kinds or any(kind.startswith("source-") for kind in kinds)):
        inner = node.find(class_=re.compile("^source-")) or node
        lang = "cpp" if any(kind in ("source-cpp", "source-c") for kind in classes(inner)) else ""
        return fenced(code(node), lang)
    if name == "div" and any(kind in ("t-li1", "t-li2", "t-li3") for kind in kinds):
        label = node.find("span", class_="t-li", recursive=False)
        first = ""
        if label:
            first = inline(label) + " "
            label.extract()
        depth = "   " * (int(next(kind for kind in kinds if kind.startswith("t-li"))[-1]) - 1)
        indent = depth + " " * len(first)
        return hanging(depth + first, blocks(node, width - len(indent)), indent)
    if name in ("ul", "ol"):
        out: list[str] = []
        for number, item in enumerate(node.find_all("li", recursive=False), 1):
            bullet = f"{number}. " if name == "ol" else "- "
            out += hanging(bullet, blocks(item, width - len(bullet)), " " * len(bullet))[:-1]
        return [*out, ""]
    if name == "dl":
        out = []
        for item in node.find_all(["dt", "dd"], recursive=False):
            body = blocks(item, width - 4)
            out += body if item.name == "dt" else ["    " + line if line else "" for line in body]
        return out
    if name == "table":
        return table(node, width)
    if name in ("hr", "br"):
        return []
    return blocks(node, width)


def blocks(node, width: int) -> list[str]:
    out: list[str] = []
    run: list[str] = []

    def flush() -> None:
        text = collapse("".join(run))
        run.clear()
        if text:
            out.extend([*textwrap.wrap(text, width), ""])

    for child in node.children:
        if isinstance(child, Comment):
            continue
        if isinstance(child, NavigableString):
            run.append(str(child))
        elif child.name in INLINE:
            run.append(child.get_text())
        else:
            flush()
            out.extend(block(child, width))
    flush()
    return out


def strip_templates(name: str) -> str:
    previous = None
    while previous != name:
        previous = name
        name = re.sub(r"<[^<>]*>", "", name)
    return name


def convert(job: tuple[str, str]) -> tuple[str, list[str]] | None:
    """Converts one page. Returns its path relative to pages/ and the names it documents."""
    source, target = job
    soup = BeautifulSoup(pathlib.Path(source).read_bytes(), "lxml")
    heading = soup.find(id="firstHeading")
    content = soup.find(id="mw-content-text")
    if not heading or not content:
        return None
    title = inline(heading)

    for node in content.select(DROP):
        node.decompose()
    for node in content.find_all("br"):
        node.replace_with("\n")

    lines = ["# " + title, "", *blocks(content, WIDTH)]
    text = re.sub(r"\n{3,}", "\n\n", "\n".join(line.rstrip() for line in lines)).strip() + "\n"
    pathlib.Path(target).parent.mkdir(parents=True, exist_ok=True)
    pathlib.Path(target).write_text(text)

    names = [title]
    if "operator" not in title:
        names += [collapse(name) for name in strip_templates(title).split(",")]
    return target, [name for name in dict.fromkeys(names) if name]


def tag_file_names(path: pathlib.Path):
    """Extra names from the doxygen tag file, mostly typedefs like std::string."""
    for compound in ET.parse(path).getroot().iter("compound"):
        name = compound.findtext("name")
        filename = compound.findtext("filename")
        if name and filename:
            yield name, filename + ".html"
        for member in compound.findall("member"):
            anchor = member.findtext("anchorfile")
            if name and anchor and member.findtext("name"):
                yield name + "::" + member.findtext("name"), anchor.removeprefix("en/")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--source", type=pathlib.Path, help="directory of an already extracted html book")
    args = parser.parse_args()

    data = pathlib.Path(os.environ.get("XDG_DATA_HOME", pathlib.Path.home() / ".local/share"))
    out = data / os.environ.get("NVIM_APPNAME", "nvim") / "cppreference"

    with tempfile.TemporaryDirectory() as tmp:
        source = args.source
        if not source:
            print("downloading", BOOK)
            archive = pathlib.Path(tmp) / "book.tar.xz"
            urllib.request.urlretrieve(BOOK, archive)
            with tarfile.open(archive) as tar:
                tar.extractall(tmp, filter="data")
            source = pathlib.Path(tmp)

        root = source / "reference" / "en"
        pages = sorted((root / "cpp").rglob("*.html"), key=lambda path: (len(path.parts), str(path)))
        shutil.rmtree(out, ignore_errors=True)
        jobs = [(str(page), str((out / "pages" / page.relative_to(root)).with_suffix(".md"))) for page in pages]
        print(f"converting {len(jobs)} pages")
        with multiprocessing.Pool() as pool:
            results = pool.map(convert, jobs, chunksize=64)

        index: dict[str, str] = {name: page for name, page in PREFERRED.items() if (out / "pages" / page).exists()}
        for result in results:
            if not result:
                continue
            target, names = result
            for name in names:
                index.setdefault(name, str(pathlib.Path(target).relative_to(out / "pages")))
        for name, page in tag_file_names(source / "cppreference-doxygen-local.tag.xml"):
            target = pathlib.Path(page).with_suffix(".md")
            if page.startswith("cpp/") and (out / "pages" / target).exists():
                index.setdefault(name, str(target))

    with (out / "index.tsv").open("w") as file:
        for name in sorted(index):
            file.write(f"{name}\t{index[name]}\n")
    print(f"{len(index)} names -> {out}")


if __name__ == "__main__":
    main()
