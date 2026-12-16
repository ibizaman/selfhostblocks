# Splits the @OPTIONS_JSON@ options block of a markdown file in two blocks:
# top-level options first, then options of submodules.
# One block is not enough as nixos-render-docs sorts the options inside a block.
#
# Usage: split-options.py <markdown file> <options.json> <option root, like shb.navidrome>

import json
import re
import sys
from pathlib import Path

markdown_path, options_path, root = Path(sys.argv[1]), sys.argv[2], sys.argv[3].split(".")

with open(options_path) as f:
    options = json.load(f)

# First-level options with options nested below them.
submodules = {opt["loc"][len(root)] for opt in options.values() if len(opt["loc"]) > len(root) + 1}


def is_toplevel(loc: list[str]) -> bool:
    return len(loc) <= len(root) or loc[len(root)] not in submodules


groups: dict[str, dict] = {"toplevel": {}, "submodules": {}}
for name, opt in options.items():
    groups["toplevel" if is_toplevel(opt["loc"]) else "submodules"][name] = opt

block_re = re.compile(
    r"^```\{=include=\} options\nid-prefix: (?P<id_prefix>.*)\nlist-id: (?P<list_id>.*)\nsource: @OPTIONS_JSON@\n```$",
    re.M,
)

markdown = markdown_path.read_text()
match = block_re.search(markdown)
if match is None:
    sys.exit(f"{markdown_path}: no options block with source @OPTIONS_JSON@")


def options_block(group: str) -> str:
    source = f"options-{group}.json"
    with open(markdown_path.parent / source, "w") as f:
        json.dump(groups[group], f)
    return f"```{{=include=}} options\nid-prefix: {match['id_prefix']}\nlist-id: {match['list_id']}-{group}\nsource: {source}\n```\n"


blocks = [options_block(group) for group in groups if groups[group]]

markdown_path.write_text(markdown[: match.start()] + "\n".join(blocks) + markdown[match.end() + 1 :])
