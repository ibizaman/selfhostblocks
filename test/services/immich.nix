{
  pkgs,
  shb,
  ...
}:
let
  port = 2283;

  adminEmail = "admin@example.com";
  adminPassword = "immichadmin";

  userEmail = "alice@example.com";
  userPassword = "AlicePassword";

  commonTestScript = shb.test.mkScripts {
    hasSSL = { node, ... }: !(isNull node.config.shb.immich.ssl);
    waitForServices =
      { ... }:
      [
        "immich-server.service"
        "postgresql.service"
        "nginx.service"
      ];
    waitForPorts =
      { ... }:
      [
        port
        80
      ];
    waitForUrls = { proto_fqdn, ... }: [ "${proto_fqdn}" ];

    serviceName = "immich-server.service";
    dataDir = "/var/lib/immich";
    initialize = ''
      def immich_curl(path, accessToken=None, data=None, method=None, succeed=True):
          call = f"curl 127.0.0.1:${toString port}/api{path}" \
               + " -H 'Content-Type: application/json'"
          if accessToken is not None:
              call += f" -H 'x-immich-session-token: {accessToken}'"
          if data is not None:
              call += f" --data {json.dumps(json.dumps(data))}"

          if method is not None:
              call += f" -X {method}"
          elif data is not None:
              call += " -X POST"

          exit_code, out = server.execute(call)
          if not succeed:
              if exit_code == 0:
                  raise Exception(f"Curl command did not fail as expected, response:\n{out}")
          else:
              if exit_code != 0:
                  raise Exception(f"Curl command did not succeed as expected, exit code: {exit_code}, response:\n{out}")

          out = json.loads(out)
          print(json.dumps(out, indent=4))
          return out

      out = immich_curl("/auth/login", data={
          "email": "${adminEmail}",
          "password": "${adminPassword}",
      })
      if "accessToken" not in out:
          raise Exception(out)
      accessToken = out["accessToken"]

      out = immich_curl("/albums", accessToken=accessToken, data={
          "albumName": "BackupTest",
      })
      if "id" not in out:
          raise Exception(out)
      albumId = out["id"]
      print(f"created: {albumId}")
    '';
    rollbackCheck = ''
      out = immich_curl("/auth/login", data={
          "email": "${adminEmail}",
          "password": "${adminPassword}",
      })
      if "accessToken" not in out:
          raise Exception(out)
      accessToken = out["accessToken"]

      out = immich_curl(f"/albums/{albumId}", accessToken=accessToken)
      if "message" not in out:
          raise Exception("Unexpected response")
    '';
    restoreCheck = ''
      out = immich_curl("/auth/login", data={
          "email": "${adminEmail}",
          "password": "${adminPassword}",
      })
      if "accessToken" not in out:
          raise Exception(out)
      accessToken = out["accessToken"]

      out = immich_curl(f"/albums/{albumId}", accessToken=accessToken)
      if "albumName" not in out:
          raise Exception(out)
      albumName = out["albumName"]
      if albumName != "BackupTest":
          raise Exception(f"retrieved wrong album {albumName}")
    '';
  };

  basic =
    { config, ... }:
    {
      imports = [
        shb.test.baseModule
        ../../modules/services/immich.nix
      ];
      # Immich requires that much memory
      virtualisation.memorySize = 4096;
      virtualisation.cores = 2;

      test = {
        subdomain = "i";
        secrets.values = [
          adminPassword
          # Headers carrying an access token or an api key.
          "x-immich-session-token:"
          "x-api-key:"
        ];
      };

      shb.immich = {
        enable = true;
        inherit (config.test) subdomain domain;

        initialAdmin = {
          name = "Admin";
          email = adminEmail;
          passwordFile.result = config.shb.hardcodedsecret.adminPassword.result;
        };
        skipOnboarding = true;

        debug = true;
      };
      shb.hardcodedsecret.adminPassword = {
        request = config.shb.immich.initialAdmin.passwordFile.request;
        settings.content = adminPassword;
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
        subdomain = "j";
      };

      test.login = {
        browser = "firefox";
        startUrl = "${config.test.proto}://${config.test.fqdn}";
        usernameFieldLabelRegex = "[Ee]mail";
        loginButtonNameRegex = "Login";
        testLoginWith = [
          {
            username = adminEmail;
            password = "badpassword";
            nextPageExpect = [
              "expect(page.get_by_text(re.compile('[Ii]ncorrect'))).to_be_visible(timeout=10000)"
            ];
          }
          {
            username = adminEmail;
            password = adminPassword;
            nextPageExpect = [
              "expect(page.get_by_text(re.compile('[Ii]ncorrect'))).not_to_be_visible(timeout=10000)"
              "expect(page.get_by_label(re.compile('^[Ee]mail'))).not_to_be_visible(timeout=10000)"
              "expect(page.get_by_label(re.compile('^[Pp]assword$'))).not_to_be_visible(timeout=10000)"
              "expect(page.get_by_text(re.compile('Click to upload'))).to_be_visible(timeout=10000)"
            ];
          }
        ];
      };
    };

  apiKeyUser =
    { config, ... }:
    {
      shb.immich.declarativeApiKeys.alice = {
        email = userEmail;
        passwordFile.result = config.shb.hardcodedsecret.userPassword.result;
        permissions = [ "user.read" ];
      };
      shb.hardcodedsecret.userPassword = {
        request = config.shb.immich.declarativeApiKeys.alice.passwordFile.request;
        settings.content = userPassword;
      };
      test.secrets = {
        values = [ userPassword ];
        files = [ config.shb.immich.declarativeApiKeys.alice.path ];
      };
    };

  https =
    { config, ... }:
    {
      test.hasSSL = true;
      shb.immich.ssl = config.shb.certs.certs.selfsigned.n;
    };

  sso =
    { config, ... }:
    {
      shb.immich = {
        ldap = {
          userGroup = "user_group";
          adminGroup = "admin_group";
        };

        sso = {
          enable = true;
          endpoint = "https://${config.shb.authelia.subdomain}.${config.shb.authelia.domain}";
          sharedSecret.result = config.shb.hardcodedsecret.immichSSOSecret.result;
          sharedSecretForAuthelia.result = config.shb.hardcodedsecret.immichSSOSecretAuthelia.result;
        };
      };

      shb.hardcodedsecret.immichSSOSecret = {
        request = config.shb.immich.sso.sharedSecret.request;
        settings.content = "immichSSOSecret";
      };

      shb.hardcodedsecret.immichSSOSecretAuthelia = {
        request = config.shb.immich.sso.sharedSecretForAuthelia.request;
        settings.content = "immichSSOSecret";
      };

      # Configure LDAP groups for group-based access control
      # shb.lldap.ensureGroups.immich_user = { };

      # shb.lldap.ensureUsers.immich_test_user = {
      #   email = "immich_user@example.com";
      #   groups = [ "immich_user" ];
      #   password.result = config.shb.hardcodedsecret.ldapImmichUserPassword.result;
      # };

      # shb.lldap.ensureUsers.regular_test_user = {
      #   email = "regular_user@example.com";
      #   groups = [ ];
      #   password.result = config.shb.hardcodedsecret.ldapRegularUserPassword.result;
      # };

      # shb.hardcodedsecret.ldapImmichUserPassword = {
      #   request = config.shb.lldap.ensureUsers.immich_test_user.password.request;
      #   settings.content = "immich_user_password";
      # };

      # shb.hardcodedsecret.ldapRegularUserPassword = {
      #   request = config.shb.lldap.ensureUsers.regular_test_user.password.request;
      #   settings.content = "regular_user_password";
      # };
    };

  clientLoginSso =
    { config, lib, ... }:
    {
      options = {
        test.login.onlyAlice = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
      };

      imports = [
        shb.test.baseModule
        shb.test.clientLoginModule
      ];

      config = {
        virtualisation.memorySize = 4096;

        test = {
          subdomain = "i";
        };

        test.login = {
          startUrl = "${config.test.proto}://${config.test.fqdn}";
          usernameFieldLabelRegex = "Username";
          passwordFieldLabelRegex = "Password";
          loginButtonNameRegex = "[Ss]ign [Ii]n";
          loginSpawnsNewPage = false;
          testLoginWith = [
            {
              username = "alice";
              password = "AlicePassword";
              nextPageExpect = [
                "page.get_by_text(re.compile('[Aa]ccept')).click()"
                "expect(page.get_by_text(re.compile('[Ii]ncorrect'))).not_to_be_visible(timeout=10000)"
                "expect(page.get_by_label(re.compile('^[Uu]sername'))).not_to_be_visible(timeout=10000)"
                "expect(page.get_by_label(re.compile('^[Pp]assword'))).not_to_be_visible(timeout=10000)"
              ];
            }
          ]
          ++ lib.optionals (!config.test.login.onlyAlice) [
            {
              username = "alice";
              password = "NotAlicePassword";
              nextPageExpect = [
                "expect(page.get_by_text(re.compile('[Ii]ncorrect'))).to_be_visible(timeout=10000)"
                "expect(page.get_by_label(re.compile('^[Uu]ser'))).to_be_visible(timeout=10000)"
              ];
            }
            {
              username = "bob";
              password = "BobPassword";
              nextPageExpect = [
                "page.get_by_text(re.compile('[Aa]ccept')).click()"
                "expect(page.get_by_text(re.compile('[Ii]ncorrect'))).not_to_be_visible(timeout=10000)"
                "expect(page.get_by_label(re.compile('^[Uu]sername'))).not_to_be_visible(timeout=10000)"
              ];
            }
            {
              username = "bob";
              password = "NotBobPassword";
              nextPageExpect = [
                "expect(page.get_by_text(re.compile('[Ii]ncorrect'))).to_be_visible(timeout=10000)"
                "expect(page.get_by_label(re.compile('^[Uu]ser'))).to_be_visible(timeout=10000)"
              ];
            }
            {
              username = "charlie";
              password = "CharliePassword";
              nextPageExpect = [
                "expect(page.get_by_text(re.compile('Authenticated'))).to_be_visible(timeout=10000)"
              ];
            }
          ];
        };
      };
    };
in
{
  basic = shb.test.runNixOSTest {
    name = "immich_basic";

    nodes.server = {
      imports = [
        basic
      ];
    };

    nodes.client = {
      imports = [
        clientLogin
      ];
    };

    testScript = commonTestScript.access;
  };

  https = shb.test.runNixOSTest {
    name = "immich_https";

    nodes.server = {
      shb.immich.settings.trash.days = 17;
      imports = [
        basic
        shb.test.certs
        https
      ];
    };

    nodes.client =
      { ... }:
      {
        imports = [
          clientLogin
        ];
      };

    testScript = commonTestScript.access.override {
      preLoginScript =
        { ... }:
        ''
          with subtest("settings without SSO or SMTP reach Immich"):
              config = json.loads(server.succeed("curl -fsS http://127.0.0.1:${toString port}/api/server/config"))
              assert config["trashDays"] == 17
        '';
    };
  };

  backup = shb.test.runNixOSTest {
    name = "immich_backup";

    nodes.server =
      { config, ... }:
      {
        imports = [
          basic
          (shb.test.backup config.shb.immich.backup)
          {
            shb.immich.declarativeApiKeys.backupKey.permissions = config.shb.immich.backupApiKey.permissions;
            shb.immich.backupApiKey.contract.result.path = config.shb.immich.declarativeApiKeys.backupKey.path;
            test.secrets.files = [ config.shb.immich.declarativeApiKeys.backupKey.path ];
          }
        ];
      };

    nodes.client = { };

    testScript =
      args@{ nodes, ... }:
      let
        keyPath = nodes.server.shb.immich.declarativeApiKeys.backupKey.path;
      in
      (commonTestScript.fullBackup args)
      + ''

        with subtest("api key file permissions"):
            server.wait_for_unit("immich-bootstrap-backupKey.service")
            print(server.succeed("stat -c '%a %U:%G %n' /var/lib/immich ${keyPath}"))
            server.succeed("[ \"$(stat -c %a /var/lib/immich)\" = 700 ]")
            server.succeed("[ \"$(stat -c %a ${keyPath})\" = 600 ]")
            server.fail("runuser -u nobody -- cat ${keyPath}")

        with subtest("state directory stays 0700 across immich-server restarts"):
            server.succeed("systemctl restart immich-server.service")
            server.succeed("[ \"$(stat -c %a /var/lib/immich)\" = 700 ]")

        with subtest("world-readable key from older versions is fixed"):
            server.succeed("chmod 0644 ${keyPath}")
            server.succeed("systemctl restart immich-bootstrap-backupKey.service")
            server.succeed("[ \"$(stat -c %a ${keyPath})\" = 600 ]")

        with subtest("admin setup leaves maintenance mode running across restarts"):
            server.succeed(r"""
                printf 'x-api-key: %s\n' "$(cat ${keyPath})" |
                  curl -fsS -H @- --json '{"action":"start"}' -o /dev/null http://127.0.0.1:${toString port}/api/admin/maintenance
            """)
            maintenance = "curl -fsS http://127.0.0.1:${toString port}/api/server/config | ${pkgs.jq}/bin/jq -e .maintenanceMode"
            server.wait_until_succeeds(maintenance)
            server.succeed("systemctl restart immich-server.service")
            server.succeed(maintenance)
      '';
  };

  apiKeyUser = shb.test.runNixOSTest {
    name = "immich_apiKeyUser";

    nodes.server = {
      imports = [
        basic
        apiKeyUser
      ];
    };

    testScript =
      { nodes, ... }:
      let
        keyPath = nodes.server.shb.immich.declarativeApiKeys.alice.path;
      in
      ''
        import json

        start_all()
        server.wait_for_unit("immich-server.service")
        server.wait_for_open_port(${toString port})

        def api(path, data=None, header=""):
            cmd = f"curl --silent --fail-with-body 127.0.0.1:${toString port}/api{path} {header}"
            if data is not None:
                cmd += f" --json '{json.dumps(data)}'"
            return json.loads(server.succeed(cmd))

        with subtest("create user"):
            token = api("/auth/login", {"email": "${adminEmail}", "password": "${adminPassword}"})["accessToken"]
            api(
                "/admin/users",
                {"email": "${userEmail}", "name": "Alice", "password": "${userPassword}"},
                f"-H 'x-immich-session-token: {token}'",
            )

        with subtest("api key belongs to the user"):
            # Create the key now that the user exists, Immich users are not declarative.
            server.succeed("systemctl restart immich-bootstrap-alice.service")
            key = server.succeed("cat ${keyPath}").strip()
            me = api("/users/me", header=f"-H 'x-api-key: {key}'")
            if me["email"] != "${userEmail}":
                raise Exception(f"API key belongs to {me['email']} instead of ${userEmail}")
      '';
  };

  sso = shb.test.runNixOSTest {
    name = "immich_sso";

    nodes.server =
      { config, ... }:
      {
        imports = [
          basic
          shb.test.certs
          https
          shb.test.ldap
          (shb.test.sso config.shb.certs.certs.selfsigned.n)
          sso
        ];
      };

    nodes.client = {
      imports = [
        clientLoginSso
      ];
    };

    testScript = commonTestScript.access;
  };
}
