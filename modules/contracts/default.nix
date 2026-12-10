{ lib }:
let
  inherit (lib) mkOption;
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
      importedModule = import module {
        inherit lib;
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
    # TODO: old style contract, move to new style
    mount = import ./mount.nix { inherit lib; };
    secret = importContract ./secret.nix;
    # TODO: old style contract, move to new style
    ssl = import ./ssl.nix { inherit lib; };
  };
in
contracts
