{
  lib,
  pkgs,
  shb,
  ...
}:
let
  testFile = name: ./${name}/test.nix;

  contracts = import ./. { inherit lib; };
  contractsWithTests = lib.filterAttrs (name: _: builtins.pathExists (testFile name)) contracts;
  importTest = name: pkgs.callPackage (testFile name) { inherit shb; };
in
lib.mapAttrs (name: _: importTest name) contractsWithTests
