#!/usr/bin/env python3
"""Check or update the README usage text and introductory example."""

import argparse
import difflib
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def code_block(text, section, language):
    heading = re.search(rf"^## {re.escape(section)}\s*$", text, re.MULTILINE)
    if not heading:
        raise ValueError(f"Missing README section: {section}")
    end = re.search(r"^## ", text[heading.end() :], re.MULTILINE)
    limit = heading.end() + end.start() if end else len(text)
    block = re.search(
        rf"^```{language}\n(.*?)^```[ \t]*$",
        text[heading.end() : limit],
        re.MULTILINE | re.DOTALL,
    )
    if not block:
        raise ValueError(f"Missing {language or 'plain'} code block in {section}")
    return heading.end() + block.start(1), heading.end() + block.end(1)


def readme_example(script):
    """The example script as shown in the README: without its shebang line."""
    return re.sub(r"\A#!.*\n(?:[ \t]*\n)*", "", script)


def usage_text(help_output):
    """The usage text as shown in the README: `extra-container --help` after its header."""
    usage = re.search(r"\A.*?Usage:\s*(.*)", help_output, re.DOTALL)
    if not usage:
        raise ValueError("extra-container help has no Usage header")
    return usage[1].rstrip("\n") + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "command",
        choices=["update-usage", "check-usage", "check-example", "update-example"],
    )
    parser.add_argument("--readme", type=Path, default=ROOT / "README.md")
    args = parser.parse_args()
    text = args.readme.read_text()
    if args.command.endswith("-usage"):
        section, language = "Usage", ""
        output = subprocess.check_output(
            [str(ROOT / "extra-container"), "--help"], text=True
        )
        expected, source, update = usage_text(output), "extra-container --help", "update-usage"
    else:
        section, language = "Example", "bash"
        expected = readme_example((ROOT / "examples/readme/example.sh").read_text())
        source, update = "examples/readme/example.sh", "update-example"
    start, end = code_block(text, section, language)
    if args.command.startswith("check-"):
        if text[start:end] != expected:
            diff = difflib.unified_diff(
                text[start:end].splitlines(keepends=True),
                expected.splitlines(keepends=True),
                fromfile=str(args.readme),
                tofile=source,
            )
            parser.exit(
                1,
                "".join(diff)
                + f"Run python3 util/readme.py {update} to sync the README.\n",
            )
        return
    updated = text[:start] + expected + text[end:]
    if updated != text:
        args.readme.write_text(updated)
        print(f"Updated {args.readme.name}")


if __name__ == "__main__":
    main()
