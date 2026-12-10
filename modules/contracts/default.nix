{
  pkgs,
  lib,
  shb,
}:
let
  inherit (lib) mkOption optionalAttrs;
  inherit (lib.types) anything submodule;

  mkContractFunctions =
    {
      mkRequest,
      mkResult,
    }:
    {
      mkRequester =
        requestCfg:
        submodule {
          options = {
            request = mkRequest requestCfg // {
              # Without this, options.*.loc loses the parent path "request".
              default = { };
            };

            result = mkResult { };
          };
        };

      mkProvider =
        providerCfg:
        (submodule {
          imports = [
            providerCfg
          ];
          options = {
            request = mkRequest { };

            result = mkResult { } // {
              # Without this, options.*.loc loses the parent path "result".
              default = { };
            };
          };
        });

      contract = submodule {
        options = {
          request = mkRequest { };

          result = mkResult { };

          settings = mkOption {
            description = ''
              Optional attribute set with options specific to the provider.
            '';
            type = anything;
          };
        };
      };
    };

  importContract =
    module:
    let
      importedModule = pkgs.callPackage module {
        shb = shb // {
          inherit contracts;
        };
      };
    in
    (mkContractFunctions {
      inherit (importedModule) mkRequest mkResult;
    })
    // (importedModule.passthru or { });

  contracts = {
    databasebackup = importContract ./databasebackup.nix;
    datasetbackup = importContract ./datasetbackup.nix;
    dashboard = importContract ./dashboard.nix;
    backup = importContract ./backup.nix;
    mount = pkgs.callPackage ./mount.nix { };
    secret = importContract ./secret.nix;
    ssl = pkgs.callPackage ./ssl.nix { };
    test = {
      secret = pkgs.callPackage ./secret/test.nix { inherit shb; };
      databasebackup = pkgs.callPackage ./databasebackup/test.nix { inherit shb; };
      datasetbackup = pkgs.callPackage ./datasetbackup/test.nix { inherit shb; };
      backup = pkgs.callPackage ./backup/test.nix { inherit shb; };
    };
  };
in
contracts
