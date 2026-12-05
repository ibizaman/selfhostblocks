{ lib, shb, ... }:
{
  imports = [
    ../../../lib/module.nix
  ];

  options.shb.contracts.datasetbackup = lib.mkOption {
    description = ''
      Contract for backing up ZFS datasets.

      The requester communicates to the provider
      the dataset to backup
      through the `request` options.

      The provider reads from the `request` options
      and backs up the requested dataset.
      It communicates to the requester what script is used
      to backup and restore the files
      through the `result` options.
    '';

    type = shb.contracts.datasetbackup.contract;
  };
}
