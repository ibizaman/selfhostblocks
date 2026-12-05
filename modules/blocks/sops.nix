{
  config,
  lib,
  shb,
  ...
}:
let
  inherit (lib) mapAttrs mkOption;
  inherit (lib.types) attrsOf anything;

  cfg = config.shb.sops;
in
{
  imports = [
    ../../lib/module.nix
  ];

  options.shb.sops = {
    secret = mkOption {
      description = "Secret following the [secret contract](./contracts-secret.html).";
      default = { };
      type = attrsOf (
        shb.contracts.secret.mkProvider (
          { name, ... }:
          {
            options = {
              settings = mkOption {
                description = ''
                  Settings specific to the Sops provider.

                  This is a passthrough option to set [sops-nix options](https://github.com/Mic92/sops-nix/blob/master/modules/sops/default.nix).

                  Note though that the `mode`, `owner`, `group`, and `restartUnits`
                  are managed by the [shb.sops.secret.<name>.request](#blocks-sops-options-shb.sops.secret._name_.request) option.
                '';

                type = attrsOf anything;
                default = { };
              };

              result = {
                path = mkOption { defaultText = "/run/secrets/\${${name}}"; };
              };
            };

            config.result = {
              path = config.sops.secrets.${name}.path;
            };
          }
        )
      );
    };
  };

  config = {
    sops.secrets =
      let
        mkSecret = n: secretCfg: secretCfg.request // secretCfg.settings;
      in
      mapAttrs mkSecret cfg.secret;
  };
}
