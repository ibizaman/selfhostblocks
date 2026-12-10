{
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    literalMD
    mkOption
    optionalAttrs
    ;
  inherit (lib.types)
    listOf
    nonEmptyListOf
    submodule
    str
    ;
in
{
  mkRequest =
    {
      user ? "",
      userText ? null,
      sourceDirectories ? [ "/var/lib/example" ],
      sourceDirectoriesText ? null,
      excludePatterns ? [ ],
      excludePatternsText ? null,
      beforeBackup ? [ ],
      beforeBackupText ? null,
      afterBackup ? [ ],
      afterBackupText ? null,
      beforeRestore ? [ ],
      beforeRestoreText ? null,
      afterRestore ? [ ],
      afterRestoreText ? null,
    }:
    mkOption {
      description = ''
        Request part of the backup contract.

        Options set by the requester module
        enforcing how to backup files.
      '';

      type = submodule {
        options = {
          user =
            mkOption {
              description = ''
                Unix user doing the backups.
              '';
              type = str;
              example = "vaultwarden";
              default = user;
            }
            // optionalAttrs (userText != null) {
              defaultText = literalMD userText;
            };

          sourceDirectories =
            mkOption {
              description = "Directories to backup.";
              type = nonEmptyListOf str;
              example = "/var/lib/vaultwarden";
              default = sourceDirectories;
            }
            // optionalAttrs (sourceDirectoriesText != null) {
              defaultText = literalMD sourceDirectoriesText;
            };

          excludePatterns =
            mkOption {
              description = "File patterns to exclude.";
              type = listOf str;
              default = excludePatterns;
            }
            // optionalAttrs (excludePatternsText != null) {
              defaultText = literalMD excludePatternsText;
            };

          beforeBackup =
            mkOption {
              description = "Hooks to run before a backup.";
              type = listOf str;
              default = beforeBackup;
            }
            // optionalAttrs (beforeBackupText != null) {
              defaultText = literalMD beforeBackupText;
            };

          afterBackup =
            mkOption {
              description = "Hooks to run after a backup.";
              type = listOf str;
              default = afterBackup;
            }
            // optionalAttrs (afterBackupText != null) {
              defaultText = literalMD afterBackupText;
            };

          beforeRestore =
            mkOption {
              description = "Hooks to run before a restore.";
              type = listOf str;
              default = beforeRestore;
            }
            // optionalAttrs (beforeRestoreText != null) {
              defaultText = literalMD beforeRestoreText;
            };

          afterRestore =
            mkOption {
              description = "Hooks to run after a restore.";
              type = listOf str;
              default = afterRestore;
            }
            // optionalAttrs (afterRestoreText != null) {
              defaultText = literalMD afterRestoreText;
            };
        };
      };
    };

  mkResult =
    {
      restoreScript ? "restore",
      backupService ? "backup.service",
    }:
    mkOption {
      description = ''
        Result part of the backup contract.

        Options set by the provider module that indicates the name of the backup and restore scripts.
      '';

      type = submodule (
        { options, ... }: {
          options = {
            restoreScript = mkOption {
              description = ''
                Name of script that can restore the database.
                One can then list snapshots with:

                ```bash
                $ ''${${options.restoreScript}} snapshots
                <snapshot 1> <metadata>
                <snapshot 2> <metadata>
                ```

                And restore the database with:

                ```bash
                $ ''${${options.restoreScript}} restore <snapshot 1>
                ```
              '';
              type = str;
              default = restoreScript;
            };

            backupService = mkOption {
              description = ''
                Name of service backing up the database.

                This script can be ran manually to backup the database:

                ```bash
                $ systemctl start ''${${options.backupService}}
                ```
              '';
              type = str;
              default = backupService;
            };
          };
        }
      );
    };

  passthru.mkRestoreScript =
    {
      name,
      user,
      backupCmd,
      restoreCmd,
      listCmd,
      execCmd,
    }:
    pkgs.writeShellApplication {
      inherit name;

      text = ''
        usage() {
          echo "$0 snapshots"
          echo "$0 backup"
          echo "$0 restore <snapshot>"
          echo "$0 exec <arg> [<args>...]"
        }

        if [ -z "''${1:-}" ]; then
          usage
          exit 0
        fi

        case "$1" in
          restore)
            shift
            snapshot="$1"

            echo "Will restore snapshot '$snapshot'"

            ${restoreCmd}
            ;;
          backup)
            shift

            ${backupCmd}
            ;;
          snapshots) 
            shift

            ${listCmd}
            ;;
          exec)
            shift

            ${execCmd} "$@"
            ;;
          *)
            usage
            exit 1
            ;;
        esac
      '';
    };
}
