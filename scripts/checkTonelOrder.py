#!/usr/bin/env python3
"""Verify that Tonel method definitions in Smalltalk source files follow Tonel order.

TonelWriter orders methods as follows:
  - *.class.st / *.trait.st: class-side methods first, then instance-side methods,
    each sorted in ascending ASCII order of the full selector.
  - *.extension.st: all methods sorted in ascending ASCII order of the full selector.

Exit status is 0 when all inspected files are in order, 1 otherwise.
"""

import argparse
from pathlib import Path
import re
import sys

METHOD_HEADER_RE = re.compile(
    r"(?m)^\{ #category : '(?:[^']|'')*' \}\r?\n(?=\S+(?: class(?:Side)?)? >> )"
)
SIGNATURE_RE = re.compile(r"^(\S+(?: class(?:Side)?)?)\s+>>\s+(.+)$")
KEYWORD_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*:")

TONEL_SUFFIXES = (".class.st", ".trait.st", ".extension.st")


def extract_selector(sig_text):
    match = SIGNATURE_RE.match(sig_text)
    if not match:
        raise ValueError(f"Unable to parse method signature: {sig_text!r}")
    cls_part, rest = match.group(1), match.group(2).strip()
    is_class_side = cls_part.endswith((" class", " classSide"))
    if ":" in rest:
        keywords = KEYWORD_RE.findall(rest)
        if not keywords:
            raise ValueError(f"Unable to extract keyword selector: {sig_text!r}")
        selector = "".join(keywords)
    else:
        selector = rest.split()[0]
    return is_class_side, selector


def parse_methods(text):
    matches = list(METHOD_HEADER_RE.finditer(text))
    methods = []
    for i, match in enumerate(matches):
        start = match.start()
        end = matches[i + 1].start() if i + 1 < len(matches) else len(text)
        block = text[start:end]
        sig_start = block.find("\n") + 1
        bracket_pos = block.find("[", sig_start)
        if bracket_pos == -1:
            lineno = text.count("\n", 0, start) + 1
            raise ValueError(f"Line {lineno}: missing '[' in method definition")
        sig = " ".join(block[sig_start:bracket_pos].split())
        is_class_side, selector = extract_selector(sig)
        lineno = text.count("\n", 0, start) + 1
        methods.append((lineno, is_class_side, selector))
    return methods


def sort_key(path, is_class_side, selector):
    if path.name.endswith(".extension.st"):
        return (selector, not is_class_side)
    return (not is_class_side, selector)


def format_method(is_class_side, selector):
    return f"class >> {selector}" if is_class_side else f">> {selector}"


def check_file(path):
    text = path.read_text(encoding="utf-8")
    methods = parse_methods(text)
    violations = []
    for i in range(1, len(methods)):
        prev_line, prev_cls, prev_sel = methods[i - 1]
        cur_line, cur_cls, cur_sel = methods[i]
        if sort_key(path, prev_cls, prev_sel) > sort_key(path, cur_cls, cur_sel):
            violations.append(
                f"{path}:{cur_line}: {format_method(cur_cls, cur_sel)} "
                f"appears after {format_method(prev_cls, prev_sel)} (line {prev_line})"
            )
    return violations


def iter_tonel_files(paths):
    for raw in paths:
        p = Path(raw)
        if p.is_dir():
            for child in sorted(p.rglob("*.st")):
                if child.name.endswith(TONEL_SUFFIXES):
                    yield child
        elif p.is_file():
            if p.name.endswith(TONEL_SUFFIXES):
                yield p
        else:
            raise FileNotFoundError(f"Path not found: {raw}")


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Check that Tonel .class.st / .trait.st / .extension.st files follow Tonel method order."
    )
    parser.add_argument(
        "paths",
        nargs="*",
        default=["smalltalksrc"],
        help="Files or directories to check (default: smalltalksrc)",
    )
    args = parser.parse_args(argv)

    checked = 0
    all_violations = []
    try:
        for path in iter_tonel_files(args.paths):
            checked += 1
            all_violations.extend(check_file(path))
    except (FileNotFoundError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if all_violations:
        for msg in all_violations:
            print(msg, file=sys.stderr)
        print(
            f"Found {len(all_violations)} Tonel method order violation(s) across {checked} file(s).",
            file=sys.stderr,
        )
        return 1

    print(f"Tonel method order OK ({checked} files checked).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
