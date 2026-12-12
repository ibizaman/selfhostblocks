{ lib, shb, ... }:
let
  supportedVersion = [
    34
    35
  ];

  adminUser = "root";
  # Test-only password: user:add enforces the default password policy.
  adminPass = "Nextcloud-Test-Admin-48!";
  oidcSecret = ''test-only-"oidc\secret'';

  commonTestScript = shb.test.mkScripts {
    hasSSL = { node, ... }: !(isNull node.config.shb.nextcloud.ssl);
    waitForServices =
      { ... }:
      [
        "phpfpm-nextcloud.service"
        "nginx.service"
      ];
    waitForUnixSocket =
      { node, ... }:
      [
        node.config.services.phpfpm.pools.nextcloud.socket
      ];
    preLoginScript =
      {
        node,
        fqdn,
        proto_fqdn,
        ...
      }:
      ''
        with subtest("fails with incorrect authentication"):
            client.fail(
                "curl -f -s --location -X PROPFIND"
                + """ -H "Depth: 1" """
                + """ -u ${adminUser}:other """
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                + " ${proto_fqdn}/remote.php/dav/files/${adminUser}/"
            )

            client.fail(
                "curl -f -s --location -X PROPFIND"
                + """ -H "Depth: 1" """
                + """ -u ${adminUser}:${adminPass} """
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                + " ${proto_fqdn}/remote.php/dav/files/other/"
            )

        with subtest("fails with incorrect path"):
            client.fail(
                "curl -f -s --location -X PROPFIND"
                + """ -H "Depth: 1" """
                + """ -u ${adminUser}:${adminPass} """
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                + " ${proto_fqdn}/remote.php/dav/files/other/"
            )

        with subtest("can access webdav"):
            client.succeed(
                "curl -f -s --location -X PROPFIND"
                + """ -H "Depth: 1" """
                + """ -u ${adminUser}:${adminPass} """
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                + " ${proto_fqdn}/remote.php/dav/files/${adminUser}/"
            )

        with subtest("can create and retrieve file"):
            client.fail(
                "curl -f -s --location -X GET"
                + """ -H "Depth: 1" """
                + """ -u ${adminUser}:${adminPass} """
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                + """ -T file """
                + " ${proto_fqdn}/remote.php/dav/files/${adminUser}/file"
            )
            client.succeed("echo 'hello' > file")
            client.succeed(
                "curl -f -s --location -X PUT"
                + """ -H "Depth: 1" """
                + """ -u ${adminUser}:${adminPass} """
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                + """ -T file """
                + " ${proto_fqdn}/remote.php/dav/files/${adminUser}/"
            )
            content = client.succeed(
                "curl -f -s --location -X GET"
                + """ -H "Depth: 1" """
                + """ -u ${adminUser}:${adminPass} """
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                + """ -T file """
                + " ${proto_fqdn}/remote.php/dav/files/${adminUser}/file"
            )
            if content != "hello\n":
                raise Exception("Got incorrect content for file, expected 'hello\n' but got:\n{}".format(content))
      '';
  };

  basic =
    { config, ... }:
    {
      imports = [
        shb.test.baseModule
        ../../modules/services/nextcloud-server.nix
      ];

      assertions = [
        {
          assertion =
            config.services.nextcloud.settings.trusted_domains == [
              config.services.nextcloud.hostName
            ];
          message = "Nextcloud's hostname must occur exactly once in trusted_domains";
        }
      ];

      test = {
        subdomain = "n";
      };

      shb.nextcloud = {
        enable = true;
        inherit (config.test) subdomain domain;

        dataDir = "/var/lib/nextcloud";
        tracing = null;
        defaultPhoneRegion = "US";

        # This option is only needed because we do not access Nextcloud at the default port in the VM.
        externalFqdn = "${config.test.fqdn}:8080";

        initialAdminUsername = adminUser;
        adminPass.result = config.shb.hardcodedsecret.adminPass.result;
        debug = false; # Enable this if needed, but beware it is _very_ verbose.
      };

      shb.hardcodedsecret.adminPass = {
        request = config.shb.nextcloud.adminPass.request;
        settings.content = adminPass;
      };
    };

  clientLogin =
    { config, ... }:
    {
      imports = [
        shb.test.baseModule
        shb.test.clientLoginModule
      ];
      virtualisation.memorySize = 4096;

      test = {
        subdomain = "n";
      };

      test.login = {
        startUrl = "http://${config.test.fqdn}";
        usernameFieldLabelRegex = "Account name";
        passwordFieldLabelRegex = "^ *[Pp]assword";
        loginButtonNameRegex = "^[Ll]og [Ii]n$";
        testLoginWith = [
          {
            username = adminUser;
            password = adminPass;
            nextPageExpect = [
              "expect(page.get_by_text('Wrong login or password')).not_to_be_visible()"
              "expect(page.get_by_role('button', name=re.compile('[Ll]og [Ii]n'))).not_to_be_visible()"
              "expect(page).to_have_title(re.compile('Dashboard'))"
            ];
          }
          # Failure is after so we're not throttled too much.
          {
            username = adminUser;
            password = adminPass + "oops";
            nextPageExpect = [
              "expect(page.get_by_text('Wrong login or password')).to_be_visible()"
            ];
          }
        ];
      };
    };

  clientLdapLogin =
    { config, ... }:
    {
      imports = [
        shb.test.baseModule
        shb.test.clientLoginModule
      ];
      virtualisation.memorySize = 4096;

      test = {
        subdomain = "n";
      };

      test.login = {
        startUrl = "http://${config.test.fqdn}";
        usernameFieldLabelRegex = "Account name";
        passwordFieldLabelRegex = "^ *[Pp]assword";
        loginButtonNameRegex = "^[Ll]og [Ii]n$";
        testLoginWith = [
          {
            username = "alice";
            password = "AlicePassword";
            nextPageExpect = [
              "expect(page.get_by_text('Wrong login or password')).not_to_be_visible()"
              "expect(page.get_by_role('button', name=re.compile('[Ll]og [Ii]n'))).not_to_be_visible()"
              "expect(page).to_have_title(re.compile('Dashboard'))"
            ];
          }
          {
            username = "alice";
            password = "NotAlicePassword";
            nextPageExpect = [
              "expect(page.get_by_text('Wrong login or password')).to_be_visible()"
            ];
          }
        ];
      };
    };

  clientSsoLogin =
    { config, ... }:
    {
      imports = [
        shb.test.baseModule
        shb.test.clientLoginModule
      ];
      virtualisation.memorySize = 4096;

      test = {
        subdomain = "n";
      };

      networking.hosts = {
        "192.168.1.2" = [ "auth.example.com" ];
      };

      test.login = {
        startUrl = "http://${config.test.fqdn}";
        # No need since Nextcloud is auto-redirecting to the SSO sign in page.
        # beforeHook = ''
        #   page.get_by_role("link", name="Sign in with SHB-Authelia").click()
        # '';
        usernameFieldLabelRegex = "Username";
        passwordFieldSelector = "get_by_label(\"Password *\")";
        loginButtonNameRegex = "[sS]ign [iI]n";
        testLoginWith = [
          {
            username = "alice";
            password = "AlicePassword";
            nextPageExpect = [
              # Locator.click uses the action timeout while waiting for its navigation.
              "page.get_by_role('button', name=re.compile('Accept')).click(timeout=2 * 60 * 1000)"
              "expect(page).to_have_title(re.compile('Dashboard'), timeout=2 * 60 * 1000)"
              "page.goto('https://${config.test.fqdn}/settings/admin')"
              "expect(page.get_by_text('Access forbidden')).to_be_visible()"
            ];
          }
          {
            username = "alice";
            password = "NotAlicePassword";
            nextPageExpect = [
              "expect(page.get_by_text('Incorrect username or password')).to_be_visible()"
            ];
          }
          {
            username = "bob";
            password = "BobPassword";
            nextPageExpect = [
              "page.get_by_role('button', name=re.compile('Accept')).click(timeout=2 * 60 * 1000)"
              "expect(page).to_have_title(re.compile('Dashboard'), timeout=2 * 60 * 1000)"
              "page.goto('https://${config.test.fqdn}/settings/admin')"
              "expect(page.get_by_text('Access forbidden')).not_to_be_visible()"
            ];
          }
          {
            username = "bob";
            password = "NotBobPassword";
            nextPageExpect = [
              "expect(page.get_by_text('Incorrect username or password')).to_be_visible()"
            ];
          }
          {
            username = "charlie";
            password = "NotCharliePassword";
            nextPageExpect = [
              "expect(page.get_by_text('Incorrect username or password')).to_be_visible()"
            ];
          }
          {
            username = "charlie";
            password = "CharliePassword";
            nextPageExpect = [
              "page.get_by_role('button', name=re.compile('Accept')).click(timeout=2 * 60 * 1000)"
              # The Nextcloud error page can exceed Playwright's assertion timeout while rendering.
              "expect(page.get_by_text('not member of the allowed groups')).to_be_visible(timeout=2 * 60 * 1000)"
            ];
          }
        ];
      };
    };

  https =
    { config, ... }:
    {
      shb.nextcloud = {
        ssl = config.shb.certs.certs.selfsigned.n;

        externalFqdn = lib.mkForce null;
      };
    };

  ldap =
    { config, ... }:
    {
      shb.nextcloud = {
        apps.ldap = {
          enable = true;
          host = "127.0.0.1";
          port = config.shb.lldap.ldapPort;
          dcdomain = config.shb.lldap.dcdomain;
          adminName = "admin";
          adminPassword.result = config.shb.hardcodedsecret.nextcloudLdapUserPassword.result;
          userGroup = "user_group";
        };
      };
      shb.hardcodedsecret.nextcloudLdapUserPassword = {
        request = config.shb.nextcloud.apps.ldap.adminPassword.request;
        settings = config.shb.hardcodedsecret.ldapUserPassword.settings;
      };
    };

  sso =
    { config, ... }:
    {
      shb.nextcloud = {
        apps.ldap = {
          userGroup = "user_group";
        };
        apps.sso = {
          enable = true;
          endpoint = "https://${config.shb.authelia.subdomain}.${config.shb.authelia.domain}";
          clientID = "nextcloud";
          adminGroup = "admin_group";

          secret.result = config.shb.hardcodedsecret.oidcSecret.result;
          secretForAuthelia.result = config.shb.hardcodedsecret.oidcAutheliaSecret.result;

          fallbackDefaultAuth = false;
        };
      };
      # Needed because OIDC somehow does not like self-signed certificates
      # which we do use in tests.
      # See https://github.com/pulsejet/nextcloud-oidc-login/issues/267
      services.nextcloud.settings.oidc_login_tls_verify = lib.mkForce false;

      shb.hardcodedsecret.oidcSecret = {
        request = config.shb.nextcloud.apps.sso.secret.request;
        settings.content = oidcSecret;
      };
      shb.hardcodedsecret.oidcAutheliaSecret = {
        request = config.shb.nextcloud.apps.sso.secretForAuthelia.request;
        # Use the PBKDF2-SHA512 hash of oidcSecret here for two reasons:
        # 1. Authelia recommends storing the hash in its configuration. Nextcloud uses the plaintext.
        #    https://www.authelia.com/integration/openid-connect/frequently-asked-questions/#how-do-i-generate-a-client-identifier-or-client-secret
        # 2. SHB inserts secret values into Authelia's YAML without escaping them.
        #    Using the plaintext here could break that YAML on the quote or backslash in oidcSecret.
        #    https://github.com/ibizaman/selfhostblocks/blob/1d977bf465f2db68892d992c301c4340bc570488/lib/default.nix#L99-L101
        settings.content = "$pbkdf2-sha512$310000$O897iNT9oG46gzDVvG.gJA$Bs4aWTtEUV5ZJXTAZ8Gghc8g4xZV0wEnXFW6L2QqEH3SSg3ynDsrkoPev8IN7qlSukb.6MASrHBfmaxq0g0kgg";
      };
    };

  previewgenerator =
    { config, ... }:
    {
      systemd.tmpfiles.settings."10-shb-nextcloud" = {
        "/srv/nextcloud".d = {
          mode = "0750";
          user = "nextcloud";
          group = "nextcloud";
        };
        "/run/nextcloud-instanceid".f = {
          mode = "0400";
          user = "nextcloud";
          group = "nextcloud";
          argument = "oc12345abcde";
        };
      };
      services.nextcloud.secrets.instanceid = "/run/nextcloud-instanceid";

      shb.nextcloud = {
        apps.previewgenerator.enable = true;
        apps.previewgenerator.debug = true;
      };
    };

  externalstorage = {
    systemd.tmpfiles.settings."10-shb-nextcloud" = {
      "/srv/nextcloud".d = {
        mode = "0750";
        user = "nextcloud";
        group = "nextcloud";
      };
    };

    shb.nextcloud = {
      apps.externalStorage = {
        enable = true;
        userLocalMount.directory = "/srv/nextcloud/$user";
        userLocalMount.mountName = "home";
      };
    };
  };

  memories =
    { config, ... }:
    {
      systemd.tmpfiles.settings."10-shb-nextcloud" = {
        "/srv/nextcloud".d = {
          mode = "0750";
          user = "nextcloud";
          group = "nextcloud";
        };
      };

      shb.nextcloud = {
        apps.memories.enable = true;
        apps.memories.vaapi = true;
      };
    };

  recognize =
    { config, ... }:
    {
      systemd.tmpfiles.settings."10-shb-nextcloud" = {
        "/srv/nextcloud".d = {
          mode = "0750";
          user = "nextcloud";
          group = "nextcloud";
        };
      };

      shb.nextcloud = {
        apps.recognize.enable = true;
      };
    };

  prometheus =
    { config, ... }:
    {
      shb.nextcloud = {
        phpFpmPrometheusExporter.enable = true;
      };
    };

  prometheusTestScript =
    { nodes, ... }:
    ''
      server.wait_for_open_unix_socket("${nodes.server.services.phpfpm.pools.nextcloud.socket}")
      server.wait_for_open_port(${toString nodes.server.services.prometheus.exporters.php-fpm.port})
      with subtest("prometheus"):
          response = server.succeed(
              "curl -sSf "
              + " http://localhost:${toString nodes.server.services.prometheus.exporters.php-fpm.port}/metrics"
          )
          print(response)
    '';

  basicTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_basic_${toString version}";

      nodes.client = {
        imports = [
          clientLogin
        ];
      };
      nodes.server = {
        imports = [
          basic
          {
            shb.nextcloud.version = version;
            shb.nextcloud.dataDir = lib.mkForce "/var/lib/nextcloud-test-data";
          }
        ];
      };

      testScript =
        inputs@{ nodes, ... }:
        (commonTestScript.access inputs)
        + ''
          with subtest("startup clears maintenance mode with a custom data directory"):
              import json
              occ = "${nodes.server.services.nextcloud.occ}/bin/nextcloud-occ"
              server.succeed(f"{occ} maintenance:mode --on")
              server.succeed("systemctl restart nextcloud-setup.service")
              assert not json.loads(server.succeed(f"{occ} status --output=json"))["maintenance"]
        '';
    };

  initialAdminTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_initial_admin_${toString version}";

      nodes.server = {
        imports = [ basic ];
        shb.nextcloud = {
          inherit version;
          dataDir = lib.mkForce "/srv/nextcloud-test";
          adminPass.result.path = lib.mkForce "/run/nextcloud-test-admin-password";
        };
      };

      testScript =
        { nodes, ... }:
        let
          occ = "${nodes.server.services.nextcloud.occ}/bin/nextcloud-occ";
        in
        ''
          import json
          import shlex

          start_all()
          server.wait_for_unit("multi-user.target")

          password_file = "${nodes.server.shb.nextcloud.adminPass.result.path}"
          changed_password = "Changed-Admin-Test-Password-72!"  # Test-only fixture.

          def set_password(password):
              server.succeed(f"printf %s {shlex.quote(password)} > {password_file}")
              server.succeed(f"chown nextcloud:nextcloud {password_file} && chmod 0400 {password_file}")

          def users():
              return json.loads(server.succeed("${occ} user:list --limit=0 --output=json"))

          def user_info():
              return json.loads(server.succeed("${occ} user:info --output=json -- ${adminUser}"))

          def expect_setup_failure():
              server.succeed("systemctl stop phpfpm-nextcloud.service")
              # Rapid failure cases must reach setup rather than systemd's start limit.
              server.succeed("systemctl reset-failed nextcloud-setup.service")
              server.fail("systemctl restart nextcloud-setup.service")
              server.succeed("systemctl reset-failed nextcloud-setup.service")
              server.fail("systemctl start phpfpm-nextcloud.service")
              server.fail("systemctl is-active phpfpm-nextcloud.service")

          def authenticate(password):
              server.wait_for_unit("phpfpm-nextcloud.service")
              server.wait_for_open_unix_socket("${nodes.server.services.phpfpm.pools.nextcloud.socket}")
              server.succeed(
                  "curl --fail --silent --show-error --request PROPFIND "
                  + "--user " + shlex.quote("${adminUser}:" + password)
                  + " --resolve ${nodes.server.test.fqdn}:80:127.0.0.1"
                  + " http://${nodes.server.test.fqdn}/remote.php/dav/files/${adminUser}/"
              )

          with subtest("missing credential prevents installation and serving"):
              expect_setup_failure()
              server.fail("test -e ${nodes.server.services.nextcloud.datadir}/config/config.php")

          for password in ("", "rootpw"):
              with subtest(f"invalid password {password!r} prevents administrator creation and serving"):
                  set_password(password)
                  expect_setup_failure()
                  assert not users()

          with subtest("correcting the password creates an administrator when no users exist"):
              set_password("${adminPass}")
              server.succeed("systemctl start phpfpm-nextcloud.service")
              server.wait_for_unit("nginx.service")
              assert "admin" in user_info()["groups"]
              authenticate("${adminPass}")

          with subtest("restarts preserve changed passwords and privileges"):
              server.succeed("${occ} group:removeuser admin ${adminUser}")
              server.succeed(
                  "NC_PASS=" + shlex.quote(changed_password)
                  + " ${occ} user:resetpassword --password-from-env ${adminUser}"
              )
              set_password("${adminPass}")
              server.succeed("systemctl restart nextcloud-setup.service")
              assert "admin" not in user_info()["groups"]
              authenticate(changed_password)

          with subtest("manual recovery can restore administrator privileges"):
              assert "admin" not in user_info()["groups"]
              server.succeed("${occ} group:adduser -- admin ${adminUser}")
              server.succeed("systemctl restart nextcloud-setup.service phpfpm-nextcloud.service")
              assert "admin" in user_info()["groups"]
              authenticate(changed_password)

          with subtest("another ordinary user prevents recreation of a deleted administrator"):
              server.succeed("NC_PASS=${adminPass} ${occ} user:add --password-from-env -- ordinary")
              server.succeed("${occ} user:delete ${adminUser}")
              server.succeed("systemctl restart nextcloud-setup.service")
              assert set(users()) == {"ordinary"}

          with subtest("deleting the last user causes administrator creation on the next start"):
              server.succeed("${occ} user:delete ordinary")
              assert not users()
              server.succeed("systemctl restart nextcloud-setup.service phpfpm-nextcloud.service")
              assert "admin" in user_info()["groups"]
              authenticate("${adminPass}")

          with subtest("resetting a disposable installation allows fresh administrator creation"):
              server.succeed("systemctl stop nextcloud-cron.timer nextcloud-cron.service nextcloud-update-db.service nextcloud-setup.service phpfpm-nextcloud.service")
              server.succeed("sudo -u postgres dropdb -- ${nodes.server.services.nextcloud.config.dbname}")
              server.succeed("sudo -u postgres createdb --owner=${nodes.server.services.nextcloud.config.dbuser} -- ${nodes.server.services.nextcloud.config.dbname}")
              server.succeed("find ${nodes.server.services.nextcloud.datadir} -mindepth 1 -maxdepth 1 -exec rm -r -- {} +")
              server.succeed("systemd-tmpfiles --create --prefix=${nodes.server.services.nextcloud.datadir}")
              server.succeed("systemctl start phpfpm-nextcloud.service nextcloud-cron.timer")
              assert "admin" in user_info()["groups"]
              authenticate("${adminPass}")
        '';
    };

  cronTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_cron_${toString version}";

      nodes.server = {
        imports = [
          basic
          {
            shb.nextcloud.version = version;
          }
        ];
      };

      nodes.client = { };

      testScript = commonTestScript.access.override {
        preLoginScript =
          {
            node,
            fqdn,
            proto_fqdn,
            ...
          }:
          ''
            def find_in_logs(unit, text):
                return server.systemctl("status {}".format(unit))[1].find(text) != -1

            with subtest("cron job succeeds"):
                server.succeed("systemctl start nextcloud-cron.service")

                def cron_finished(_):
                    status = server.get_unit_info("nextcloud-cron")["ActiveState"]
                    if status == "failed":
                        raise Exception("Nextcloud cron job failed")
                    return status == "inactive"

                retry(cron_finished, timeout_seconds=300)

                if not find_in_logs("nextcloud-cron", "nextcloud-cron.service: Deactivated successfully."):
                    raise Exception("Nextcloud cron job did not finish successfully.")
          '';
      };
    };

  backupTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_backup_${toString version}";

      nodes.server =
        { config, ... }:
        {
          imports = [
            basic
            {
              shb.nextcloud.version = version;
            }
            (shb.test.backup config.shb.nextcloud.backup)
          ];
        };

      nodes.client = { };

      testScript = commonTestScript.backup;
    };

  httpsTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_https_${toString version}";

      nodes.server = {
        imports = [
          basic
          {
            shb.nextcloud.version = version;
          }
          shb.test.certs
          https
        ];
      };

      nodes.client = { };

      # TODO: Test login
      testScript = commonTestScript.access;
    };

  previewGeneratorTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_previewGenerator_${toString version}";

      nodes.server = {
        imports = [
          basic
          {
            shb.nextcloud.version = version;
          }
          shb.test.certs
          https
          previewgenerator
        ];
      };

      nodes.client = { };

      testScript =
        inputs@{ nodes, ... }:
        (commonTestScript.access inputs)
        + ''
          with subtest("preview generator job succeeds"):
              server.succeed("systemctl start nextcloud-cron-previewgenerator.service")
              assert "Specifications:" in server.succeed("journalctl --unit=nextcloud-cron-previewgenerator.service --no-pager")
        '';
    };

  externalStorageTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_externalStorage_${toString version}";

      nodes.server = {
        imports = [
          basic
          {
            shb.nextcloud.version = version;
          }
          shb.test.certs
          https
          externalstorage
        ];
      };

      nodes.client = { };

      testScript = commonTestScript.access;
    };

  memoriesTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_memories_${toString version}";

      nodes.server = {
        imports = [
          basic
          {
            shb.nextcloud.version = version;
          }
          shb.test.certs
          https
          memories
        ];
      };

      nodes.client = { };

      testScript =
        inputs@{ nodes, ... }:
        (commonTestScript.access inputs)
        + ''
          with subtest("Memories repair steps complete"):
              setup_log = server.succeed("journalctl --unit=nextcloud-setup.service --no-pager")
              assert "exiftool binary is configured:" in setup_log
              assert "proc_open failed:" not in setup_log
        '';
    };

  recognizeTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_recognize_${toString version}";

      nodes.server = {
        imports = [
          basic
          {
            shb.nextcloud.version = version;
          }
          shb.test.certs
          https
          recognize
        ];
      };

      nodes.client = { };

      testScript = commonTestScript.access;
    };

  ldapTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_ldap_${toString version}";

      nodes.server =
        { config, ... }:
        {
          imports = [
            basic
            {
              shb.nextcloud.version = version;
            }
            shb.test.certs
            https
            shb.test.ldap
            ldap
          ];
        };

      nodes.client = {
        imports = [
          clientLdapLogin
        ];
      };

      testScript = commonTestScript.access.override (args: {
        preLoginScript =
          inputs:
          let
            occ = "${inputs.node.config.services.nextcloud.occ}/bin/nextcloud-occ";
          in
          ''
            with subtest("LDAP users prevent automatic administrator creation"):
                users = json.loads(server.succeed("${occ} user:list --output=json --limit=0"))
                assert "alice" in users
                assert "${adminUser}" not in users

            with subtest("provision a local account for the WebDAV checks"):
                server.succeed("NC_PASS=${adminPass} ${occ} user:add --password-from-env --group=admin -- ${adminUser}")
          ''
          + args.preLoginScript inputs;
      });
    };

  ssoTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_sso_${toString version}";

      nodes.server =
        { config, ... }:
        {
          imports = [
            basic
            {
              shb.nextcloud.version = version;
            }
            shb.test.certs
            https
            shb.test.ldap
            (shb.test.sso config.shb.certs.certs.selfsigned.n)
            sso
            (
              { config, ... }:
              {
                networking.hosts = {
                  "127.0.0.1" = [ config.test.fqdn ];
                };
              }
            )
          ];
        };

      nodes.client = {
        imports = [
          clientSsoLogin
          (
            { config, ... }:
            {
              networking.hosts = {
                "192.168.1.2" = [ config.test.fqdn ];
              };
            }
          )
        ];
      };

      testScript = commonTestScript.access;
    };

  prometheusTest =
    version:
    shb.test.runNixOSTest {
      name = "nextcloud_prometheus_${toString version}";

      nodes.server =
        { config, ... }:
        {
          imports = [
            basic
            {
              shb.nextcloud.version = version;
            }
            prometheus
          ];
        };

      nodes.client = { };

      testScript = prometheusTestScript;
    };

  upgradeTest = shb.test.runNixOSTest {
    name = "nextcloud_upgrade_34_35";

    nodes.server = {
      imports = [
        basic
        {
          shb.nextcloud.version = 34;

          specialisation.nextcloud35.configuration = {
            shb.nextcloud.version = lib.mkForce 35;
            shb.nextcloud.initialAdminUsername = lib.mkForce "replacement-admin";
          };
        }
      ];
    };

    nodes.client = { };

    testScript =
      { nodes, ... }:
      let
        nextcloud34Occ = "${nodes.server.services.nextcloud.occ}/bin/nextcloud-occ";
        nextcloud35Occ = "${nodes.server.specialisation.nextcloud35.configuration.services.nextcloud.occ}/bin/nextcloud-occ";
        switch = "${nodes.server.system.build.toplevel}/specialisation/nextcloud35/bin/switch-to-configuration test";
        webdavUrl = "http://${nodes.server.test.fqdn}/remote.php/dav/files/${adminUser}/upgrade-marker";
        curl =
          "curl --fail --silent --show-error --user ${adminUser}:${adminPass}"
          + " --resolve ${nodes.server.test.fqdn}:80:127.0.0.1";
      in
      ''
        import json

        start_all()
        server.wait_for_unit("multi-user.target")
        server.wait_for_unit("phpfpm-nextcloud.service")

        with subtest("Nextcloud 34 is ready"):
            status = json.loads(server.succeed("${nextcloud34Occ} status --output=json"))
            assert status["installed"]
            assert status["versionstring"].startswith("34.")
            assert not status["maintenance"]

        with subtest("create data before the upgrade"):
            server.succeed("printf 'survives upgrade' > /tmp/upgrade-marker")
            server.succeed("${curl} --upload-file /tmp/upgrade-marker ${webdavUrl}")
            server.succeed("runuser -u nextcloud -- sh -c 'umask 077; printf test-only-trace > /var/log/xdebug/upgrade-test'")

        with subtest("upgrade to Nextcloud 35"):
            server.succeed("${switch}")
            server.wait_for_unit("phpfpm-nextcloud.service")
            status = json.loads(server.succeed("${nextcloud35Occ} status --output=json"))
            assert status["installed"]
            assert status["versionstring"].startswith("35.")
            assert not status["maintenance"]

        with subtest("data and accounts survive changed initial username on upgrade"):
            assert "replacement-admin" not in json.loads(server.succeed("${nextcloud35Occ} user:list --output=json"))
            content = server.succeed("${curl} ${webdavUrl}")
            assert content == "survives upgrade"

        with subtest("trace files survive and remain writable after upgrade"):
            assert server.succeed("runuser -u nextcloud -- cat /var/log/xdebug/upgrade-test") == "test-only-trace"
            server.succeed("runuser -u nextcloud -- touch /var/log/xdebug/after-upgrade-test")
      '';
  };

  versionedTests = v: {
    "basic_${toString v}" = basicTest v;

    "initial_admin_${toString v}" = initialAdminTest v;

    "cron_${toString v}" = cronTest v;

    "backup_${toString v}" = backupTest v;

    "https_${toString v}" = httpsTest v;

    "previewGenerator_${toString v}" = previewGeneratorTest v;

    "externalStorage_${toString v}" = externalStorageTest v;

    "ldap_${toString v}" = ldapTest v;

    "sso_${toString v}" = ssoTest v;

    "prometheus_${toString v}" = prometheusTest v;

    "memories_${toString v}" = memoriesTest v;
    "recognize_${toString v}" = recognizeTest v;
  };
in
(lib.foldl (all: v: lib.mergeAttrs all (versionedTests v)) { } supportedVersion)
// {
  upgrade_34_35 = upgradeTest;
}
