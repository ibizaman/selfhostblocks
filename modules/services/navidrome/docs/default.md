# Navidrome Service {#services-navidrome}

Defined in [`/modules/services/navidrome.nix`](@REPO@/modules/services/navidrome.nix).

This NixOS module is a service that sets up a [Navidrome](https://www.navidrome.org/) instance.

This module augments the module from nixpkgs by integrating it with SHB blocks to 
declaratively set up SSL, backups, SSO and more.

## Features {#services-navidrome-features}

- Declarative SSO configuration. [Manual](#services-navidrome-usage-sso).
- Access through subdomain using Nginx reverse proxy. [Manual](#services-navidrome-usage).
- Access through HTTPS using Nginx reverse proxy. [Manual](#services-navidrome-usage).
- Integration with the mount contract for providing the underlying filesystem for the state directory. [Manual](#services-navidrome-usage-mount).
- Backup of the state and music directories through the [backup block](#contract-backup-providers). [Manual](#services-navidrome-usage-backup).
- Integration with the [dashboard contract](#contract-dashboard) for displaying user facing application in a dashboard. [Manual](#services-navidrome-usage-applicationdashboard).
- [Integration Tests](@REPO@/test/services/navidrome.nix) which validate among others the SSO login flow.

## Import {#services-navidrome-import}

To import SHB's Navidrome module, add this import:

<!-- eval -->
```nix
{ inputs, ... }:
{
  imports = [ inputs.selfhostblocks.nixosModules.navidrome ];
}
```
<!-- /eval -->

## Usage {#services-navidrome-usage}

The following snippet enables Navidrome and makes it available under the 
`music.example.com` endpoint.

It also includes a minimal setup of the SSL block
Navidrome relies on. See the [SSL block](#block-ssl-impl-lets-encrypt)
documentation for how to fully configure it.

<!-- eval -->
```nix
{ config, inputs, ... }:
let
  domain = "example.com";
in
{
  imports = [
    inputs.selfhostblocks.nixosModules.ssl
  ];

  shb.certs.certs.letsencrypt.${domain} = {
    inherit domain;
    dnsProvider = "linode";
    adminEmail = "admin@${domain}";
    credentialsFile = "/path/to/secret/file";
  };

  shb.navidrome = {
    enable = true;
    inherit domain;
    subdomain = "music";

    ssl = config.shb.certs.certs.letsencrypt.${domain};

    settings = {
      EnableUserEditing = true;
    };
  };
}
```
<!-- /eval -->

## SSO {#services-navidrome-usage-sso}

SSO is supported, but Navidrome's usage has a few caveats:

- Navidrome is limited to forward auth.
  Navidrome receives a request header from Authelia containing the information of the logged in user.
  The Navidrome project is working on [supporting OIDC](https://github.com/navidrome/navidrome/discussions/5803).
- Navidrome does auto-register new users but does not support roles.
  There is no way to distinguish users from admins.
- The first user to sign in becomes admin and must manage roles for following users imperatively.

See [shb.navidrome.sso](#services-navidrome-options-shb.navidrome.sso) submodule for all possible options.

The following snippet also includes a minimal setup of the Authelia and lldap block
Navidrome relies on. See the [Authelia block](#blocks-authelia-usage-configuration)
and [LLDAP block](#blocks-lldap-usage-configuration) documentation for how to fully configure them.

<!-- eval -->
```nix
{ config, inputs, ... }:
{
  imports = [
    inputs.selfhostblocks.nixosModules.authelia
    inputs.selfhostblocks.nixosModules.lldap
  ];

  shb.lldap.ensureGroups = {
    ${config.shb.navidrome.sso.userGroup} = { };
  };

  shb.authelia = {
    inherit (config.shb.navidrome) domain;
    subdomain = "auth";
  };

  shb.navidrome = {
    sso = {
      enable = true;
      endpoint = "https://${config.shb.authelia.subdomain}.${config.shb.authelia.domain}";
      userGroup = "navidrome_user";
    };
  };
}
```
<!-- /eval -->

Extra settings for Navidrome can be added
in the [shb.navidrome.settings](#services-navidrome-options-shb.navidrome.settings) option.

## Mount Point {#services-navidrome-usage-mount}

The mount option lets you specify a filesystem for Navidrome's data directory.
For example, using the [ZFS block](#blocks-zfs):

<!-- eval -->
```nix
{ config, inputs, ... }:
{
  imports = [
    inputs.selfhostblocks.nixosModules.zfs
  ];

  shb.zfs.pools."data".datasets."navidrome" = config.shb.navidrome.mount;
}
```
<!-- /eval -->

## Backup {#services-navidrome-usage-backup}

Backing up both Navidrome's music and data folders using the [Restic block](#blocks-restic) is done like so:

<!-- eval -->
```nix
{ config, inputs, ... }:
{
  imports = [
    inputs.selfhostblocks.nixosModules.restic
  ];

  shb.restic.instances."navidrome" = {
    request = config.shb.navidrome.backup.request;
    settings = {
      enable = true;
      repository.path = "/srv/backups/navidrome";
    };
  };
}
```
<!-- /eval -->

The name `"navidrome"` in the `instances` can be anything.
The [shb.navidrome.backup](#services-navidrome-options-shb.navidrome.backup) option
provides what directories to backup (`musicDir` and `dataDir`).
You can define any number of Restic instances to backup Navidrome multiple times.

## Application Dashboard {#services-navidrome-usage-applicationdashboard}

Integration with the [dashboard contract](#contract-dashboard) is provided
by the [dashboard option](#services-navidrome-options-shb.navidrome.dashboard).

For example using the [Homepage](#services-homepage) service:

<!-- eval -->
```nix
{ config, inputs, ... }:
{
  imports = [
    inputs.selfhostblocks.nixosModules.homepage
  ];

  shb.homepage.servicesGroups.Media.services.Navidrome = {
    sortOrder = 1;
    dashboard.request = config.shb.navidrome.dashboard.request;
  };
}
```
<!-- /eval -->

## Options Reference {#services-navidrome-options}

```{=include=} options
id-prefix: services-navidrome-options-
list-id: selfhostblocks-services-navidrome-options
source: @OPTIONS_JSON@
```
