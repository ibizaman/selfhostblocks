{
  pkgs,
  lib,
  self,
  system,
}:
markdownFile:
let
  # Parses the markdown with pandoc. Requires import-from-derivation.
  extractEvalBlocks =
    file:
    let
      json = pkgs.runCommand "eval-blocks.json" { nativeBuildInputs = [ pkgs.pandoc ]; } ''
        pandoc --from commonmark --to ${./extract-eval-blocks.lua} --output $out ${file}
      '';
    in
    builtins.fromJSON (builtins.readFile json);

  blocks = extractEvalBlocks markdownFile;

  snippetFiles = lib.imap0 (i: block: builtins.toFile "doc-snippet-${toString i}.nix" block) blocks;

  nixosSystem = import "${pkgs.path}/nixos/lib/eval-config.nix";

  evaluated = nixosSystem {
    inherit system;
    specialArgs = {
      inputs = self.inputs // {
        selfhostblocks = self;
      };
    };
    modules = [
      {
        boot.loader.grub.enable = false;
        fileSystems."/" = {
          device = "nodev";
          fsType = "tmpfs";
        };
        system.stateVersion = lib.trivial.release;
      }
    ]
    ++ map import snippetFiles;
  };
in
# As in nixos/modules/system/activation/top-level.nix.
lib.asserts.checkAssertWarn evaluated.config.assertions evaluated.config.warnings (
  pkgs.runCommand "check-doc-snippets-${baseNameOf (dirOf markdownFile)}" { } ''
    touch $out
  ''
)
