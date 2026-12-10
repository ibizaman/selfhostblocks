{ pkgs, lib, ... }:
let
  shb = (import ./default.nix { inherit pkgs lib; });
in
{
  _module.args = { inherit shb; };
}
