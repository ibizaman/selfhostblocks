# Returns an attrset of checks, one per markdown file under root with <!-- eval --> blocks in it.
{
  lib,
  checkDocSnippets,
}:
{
  # Directory to search for markdown files.
  root,
  # [ component ] -> [ component ]
  #
  # Input: path components of a markdown file relative to root, without the .md extension.
  # Output: parts of a unique check name, which get joined with "_".
  #
  # For example, services/navidrome/docs/default.md gives [ "services" "navidrome" "docs" "default" ].
  checkName,
}:
let
  hasEvalBlocks =
    file: lib.hasSuffix ".md" file && lib.hasInfix "<!-- eval -->" (builtins.readFile file);

  components =
    file: lib.path.subpath.components (lib.removeSuffix ".md" (lib.path.removePrefix root file));

  identifier = file: lib.concatStringsSep "_" (checkName (components file));
in
lib.listToAttrs (
  map (file: lib.nameValuePair (identifier file) (checkDocSnippets file)) (
    lib.filter hasEvalBlocks (lib.filesystem.listFilesRecursive root)
  )
)
