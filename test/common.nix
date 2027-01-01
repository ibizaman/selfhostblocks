{ pkgs, lib }:
let
  inherit (lib)
    attrByPath
    concatStrings
    hasAttr
    mapAttrsToList
    mkOption
    optionalString
    ;
  inherit (lib.types)
    bool
    enum
    listOf
    nullOr
    submodule
    str
    ;

  baseImports = {
    imports = [
      (pkgs.path + "/nixos/modules/profiles/headless.nix")
      (pkgs.path + "/nixos/modules/profiles/qemu-guest.nix")
    ];
  };

  accessScript = lib.makeOverridable (
    {
      hasSSL,
      waitForServices ? s: [ ],
      waitForPorts ? p: [ ],
      waitForUnixSocket ? u: [ ],
      waitForUrls ? u: [ ],
      postWaitAfterStartScript ? { ... }: "",
      preLoginScript ? { ... }: "",
      postLoginScript ? { ... }: "",
      redirectSSO ? false,
      init ? true,
      ...
    }:
    { nodes, ... }:
    let
      cfg = nodes.server.test;

      fqdn = "${cfg.subdomain}.${cfg.domain}";
      proto_fqdn = if hasSSL args then "https://${fqdn}" else "http://${fqdn}";

      args = {
        node.name = "server";
        node.config = nodes.server;
        inherit fqdn proto_fqdn;
      };

      autheliaEnabled = (hasAttr "authelia" nodes.server.shb) && nodes.server.shb.authelia.enable;
      lldapEnabled = (hasAttr "lldap" nodes.server.shb) && nodes.server.shb.lldap.enable;
    in
    (lib.optionalString init ''
      import json
      import os
      import pathlib

      start_all()
      client.wait_for_unit("multi-user.target")

      def curl(target, format, endpoint, data="", extra=""):
          cmd = ("curl --show-error --location"
                + " --cookie-jar cookie.txt"
                + " --cookie cookie.txt"
                + " --connect-to ${fqdn}:443:server:443"
                + " --connect-to ${fqdn}:80:server:80"
                # Client must be able to resolve talking to auth server
                + " --connect-to auth.${cfg.domain}:443:server:443"
                + (f" --data '{data}'" if data != "" else "")
                + (f" --silent --output /dev/null --write-out '{format}'" if format != "" else "")
                + (f" {extra}" if extra != "" else "")
                + f" {endpoint}")
          print(cmd)
          _, r = target.execute(cmd)
          print(r)
          try:
              return json.loads(r)
          except:
              return r

      def unline_with(j, s):
          return j.join((x.strip() for x in s.split("\n")))
    '')
    + (
      let
        script = postWaitAfterStartScript args;
      in
      lib.optionalString (script != "") script
    )
    + lib.strings.concatMapStrings (s: ''server.wait_for_unit("${s}")'' + "\n") (
      waitForServices args
      ++ (lib.optionals autheliaEnabled [ "authelia-auth.${cfg.domain}.service" ])
      ++ (lib.optionals lldapEnabled [ "lldap.service" ])
    )
    + lib.strings.concatMapStrings (p: "server.wait_for_open_port(${toString p})" + "\n") (
      waitForPorts args
      # TODO: when the SSO block exists, replace this hardcoded port.
      ++ (lib.optionals autheliaEnabled [
        9091 # nodes.server.services.authelia.instances."auth.${domain}".settings.server.port
      ])
    )
    + lib.strings.concatMapStrings (u: ''server.wait_for_open_unix_socket("${u}")'' + "\n") (
      waitForUnixSocket args
    )
    + ''
      if ${if hasSSL args then "True" else "False"}:
          server.copy_from_machine("/etc/ssl/certs/ca-certificates.crt")
          client.succeed("rm -r /etc/ssl/certs")
          client.copy_from_host(str(pathlib.Path(os.environ.get("out", os.getcwd())) / "ca-certificates.crt"), "/etc/ssl/certs/ca-certificates.crt")

    ''
    # Making a curl request to an URL needs to happen after we copied the certificates over,
    # otherwise curl will not be able to verify the "legitimacy of the server".
    + lib.strings.concatMapStrings (
      u:
      let
        url = if builtins.isString u then u else u.url;
        status = if builtins.isString u then 200 else u.status;
      in
      ''
        with subtest("Wait for URL ${url} returning ${toString status}"):
            import time

            done = False
            count = 15
            while not done and count > 0:
                response = curl(client, """{"code":%{response_code}}""", "${url}")
                time.sleep(5)
                count -= 1
                if isinstance(response, dict):
                    done = response.get('code') == ${toString status}
            if not done:
                raise Exception(f"Response was never ${toString status}, got last: {response}")
      ''
      + "\n"
    ) (waitForUrls args)
    + (
      if (!redirectSSO) then
        ''
          with subtest("access"):
              response = curl(client, """{"code":%{response_code}}""", "${proto_fqdn}")

              if response['code'] != 200:
                  raise Exception(f"Code is {response['code']}")
        ''
      else
        ''
          with subtest("unauthenticated access is not granted"):
              response = curl(client, """{"code":%{response_code},"auth_host":"%{urle.host}","auth_query":"%{urle.query}","all":%{json}}""", "${proto_fqdn}")

              if response['code'] != 200:
                  raise Exception(f"Code is {response['code']}")
              if response['auth_host'] != "auth.${cfg.domain}":
                  raise Exception(f"auth host should be auth.${cfg.domain} but is {response['auth_host']}")
              if response['auth_query'] != "rd=${proto_fqdn}/":
                  raise Exception(f"auth query should be rd=${proto_fqdn}/ but is {response['auth_query']}")
        ''
    )
    + (
      let
        script = preLoginScript args;
      in
      lib.optionalString (script != "") script
    )
    + (optionalString (hasAttr "test" nodes.server && hasAttr "login" nodes.server.test) ''
      with subtest("Login from server"):
          code, logs = server.execute("login_playwright")
          print(logs)
          try:
              server.succeed("""
                mkdir -p /tmp/shared/
                cp -r trace /tmp/shared/
              """)
              server.copy_from_machine("trace")
          except:
              print("No trace found on server")
          if code != 0:
              raise Exception("login_playwright did not succeed")
    '')
    + (optionalString (hasAttr "test" nodes.client && hasAttr "login" nodes.client.test) ''
      with subtest("Login from client"):
          code, logs = client.execute("login_playwright")
          print(logs)
          try:
              client.succeed("""
                mkdir -p /tmp/shared/
                cp -r trace /tmp/shared/
              """)
              client.copy_from_machine("trace")
          except:
              print("No trace found on client")
          if code != 0:
              raise Exception("login_playwright did not succeed")
    '')
    + (
      let
        script = postLoginScript args;
      in
      lib.optionalString (script != "") script
    )
  );

  backupScript =
    args:
    (accessScript args).override {
      postWaitAfterStartScript =
        { proto_fqdn, ... }:
        ''
          with subtest("backup"):
              server.succeed("systemctl start restic-backups-testinstance_opt_repos_A")
        '';
    };

  fullBackupScript =
    args@{
      serviceName,
      dataDir,
      initialize,
      rollbackCheck,
      restoreCheck,
      ...
    }:
    let
      accessArgs = builtins.removeAttrs args [
        "serviceName"
        "dataDir"
        "initialize"
        "rollbackCheck"
        "restoreCheck"
      ];
    in
    (accessScript accessArgs).override {
      postLoginScript =
        { ... }:
        ''
          with subtest("backup"):
              server.succeed("systemctl start restic-backups-testinstance_opt_repos_A")

          with subtest("list snapshots"):
              snapshots = server.succeed("restic-backups-testinstance_opt_repos_A snapshots").splitlines()
              if len(snapshots) != 1:
                  raise Exception(f"Expected to find 1 snapshot after the backup, got {len(snapshots)}")
              snapshot = snapshots[0]

          with subtest("initialize"):
              ${indent_newlines initialize}
              ${indent_newlines restoreCheck}

          with subtest("backup"):
              server.succeed("systemctl start restic-backups-testinstance_opt_repos_A")

          with subtest("list snapshots"):
              snapshots = server.succeed("restic-backups-testinstance_opt_repos_A snapshots").splitlines()
              if len(snapshots) != 2:
                  raise Exception(f"Expected to find 2 snapshots after the backup, got {len(snapshots)}")
              print(f"Snapshots:\n{"\n".join(snapshots)}")

          with subtest("rollback"):
              print(f"Rolling back to {snapshots[0]}")
              server.succeed(f"restic-backups-testinstance_opt_repos_A restore {snapshots[0]}")

          with subtest("rollbackCheck"):
              ${indent_newlines rollbackCheck}

          with subtest("restore"):
              print(f"Rolling back to {snapshots[1]}")
              server.succeed(f"restic-backups-testinstance_opt_repos_A restore {snapshots[1]}")

          with subtest("restoreCheck"):
              ${indent_newlines restoreCheck}
        '';
    };

  indent_newlines =
    value:
    let
      indent = "    ";
    in
    builtins.replaceStrings [ "\n" ] [ "\n${indent}" ] value;

  hasSecrets =
    secrets:
    secrets != null && (secrets.values != [ ] || secrets.files != [ ] || (secrets.paths or [ ]) != [ ]);

  # Hardcoded secrets are test fixtures and must not appear in program arguments either.
  # Very short fixtures are skipped: substring matching would trigger on ordinary arguments.
  hardcodedSecrets =
    node:
    let
      secrets = attrByPath [ "shb" "hardcodedsecret" ] null node;
    in
    if secrets == null then
      {
        values = [ ];
        files = [ ];
        paths = [ ];
      }
    else
      let
        entries = mapAttrsToList (_: secret: secret) secrets;
        hasContent = v: v != null && builtins.stringLength v >= 8;
        fileSecrets = map (secret: secret.result.path) (
          lib.filter (secret: secret.settings.content == null) entries
        );
      in
      {
        values = lib.filter hasContent (map (secret: secret.settings.content) entries);
        files = fileSecrets;
        paths = map (secret: secret.result.path) entries;
      };

  specialisationsOf =
    node:
    if node ? specialisation then
      mapAttrsToList (_: spec: spec.configuration) node.specialisation
    else
      [ ];

  nodeSecrets =
    node:
    let
      explicit = attrByPath [ "test" "secrets" ] null node;
      hardcoded = hardcodedSecrets node;
      explicitValues = if explicit == null then [ ] else explicit.values;
      explicitFiles = if explicit == null then [ ] else explicit.files;
      specSecrets = map nodeSecrets (specialisationsOf node);
    in
    {
      values = lib.unique (explicitValues ++ hardcoded.values ++ lib.concatMap (s: s.values) specSecrets);
      files = lib.unique (explicitFiles ++ hardcoded.files ++ lib.concatMap (s: s.files) specSecrets);
      paths = lib.unique (hardcoded.paths ++ lib.concatMap (s: s.paths) specSecrets);
    };

  testSecretsOption = mkOption {
    description = ''
      Secrets that must never be passed as a program argument
      since any local user can read them in /proc/<pid>/cmdline.

      Every program started on this node is recorded with the audit framework
      and the test fails at the end if one of these secrets appeared in its arguments.
      Commands run by the test script itself are not recorded.

      Hardcoded secrets declared with `shb.hardcodedsecret` are added automatically.
    '';
    default = { };
    type = submodule {
      options = {
        values = mkOption {
          description = "Secret values.";
          type = listOf str;
          default = [ ];
        };
        files = mkOption {
          description = "Files whose content is a secret, read at the end of the test.";
          type = listOf str;
          default = [ ];
        };
      };
    };
  };

  hasAnySecrets =
    config:
    hasSecrets (attrByPath [ "test" "secrets" ] null config)
    || (
      let
        secrets = attrByPath [ "shb" "hardcodedsecret" ] null config;
      in
      secrets != null && secrets != { }
    )
    || lib.any hasAnySecrets (
      mapAttrsToList (_: spec: spec.configuration) (config.specialisation or { })
    );

  # Applied to every test node so tests not using `shb.test.baseModule` are
  # checked as well, including nodes that only define secrets in a
  # specialisation.
  secretDefaults =
    { config, lib, ... }:
    {
      options.test.secrets = testSecretsOption;

      config = lib.mkIf (hasAnySecrets config) {
        security.auditd.enable = true;
        security.audit = {
          # Only record programs not started by the test script, see below.
          rules = [ "-a exit,always -F arch=b64 -S execve -F auid=unset" ];
          backlogLimit = 8192;
        };
        # Commands run by the test script descend from the backdoor shell.
        # Giving it a login uid excludes them from the audit rule above.
        systemd.services.backdoor.script = lib.mkBefore ''
          echo 0 > /proc/self/loginuid || echo "Could not set the login uid, test commands will be audited too." >&2
        '';
      };
    };

  # Appended to every test, see the test.secrets option.
  secretsCheckScript =
    nodes:
    let
      checks = mapAttrsToList (
        name: node:
        let
          secrets = nodeSecrets node;
        in
        optionalString (hasSecrets secrets) ''
          with subtest("no secret is passed as a program argument on ${name}"):
              assert_no_secrets_in_argv(${name}, ${builtins.toJSON secrets.values}, ${builtins.toJSON secrets.files}, ${builtins.toJSON secrets.paths})
        ''
      ) nodes;
    in
    optionalString (concatStrings checks != "") (
      ''
        import re

        def assert_no_secrets_in_argv(machine, values, files, paths):
            secrets = values + [machine.succeed(f"cat {f}").strip() for f in files]
            code, execs = machine.execute("${pkgs.audit}/bin/ausearch --input-logs --interpret --message EXECVE")
            if code != 0 or not execs.strip():
                raise Exception(f"No program execution was recorded by the audit log, cannot check secrets:\n{execs}")
            # Secret file names derive from their configuration attribute, which
            # can match the fixture value in tests. Ignore the paths themselves.
            for path in files + paths:
                if path:
                    execs = execs.replace(path, "<secret-file>")
            execs = re.sub(r'/[^\s"]*hardcodedsecret_[^\s"]*', "<secret-file>", execs)
            for secret in secrets:
                if secret and secret in execs:
                    lines = [l for l in execs.splitlines() if secret in l]
                    raise Exception(f"Secret {secret!r} was passed as a program argument, readable by any user in /proc/<pid>/cmdline:\n" + "\n".join(lines))
      ''
      + concatStrings checks
    );

  withSecretsCheck =
    testScript:
    if lib.isFunction testScript then
      lib.setFunctionArgs (args: testScript args + secretsCheckScript args.nodes) (
        lib.functionArgs testScript // { nodes = false; }
      )
    else
      { nodes, ... }: testScript + secretsCheckScript nodes;
in
{
  inherit baseImports accessScript;

  runNixOSTest =
    args:
    pkgs.testers.runNixOSTest (
      {
        interactive.sshBackdoor.enable = true;
      }
      // args
      // {
        defaults = {
          imports = [
            (args.defaults or { })
            secretDefaults
          ];
        };
      }
      // lib.optionalAttrs (args ? testScript) {
        testScript = withSecretsCheck args.testScript;
      }
    );

  mkScripts = args: {
    access = accessScript args;
    backup = backupScript args;
    fullBackup = fullBackupScript args;
  };

  baseModule =
    { config, ... }:
    {
      options.test = {
        domain = mkOption {
          type = str;
          default = "example.com";
        };
        subdomain = mkOption {
          type = str;
        };
        fqdn = mkOption {
          type = str;
          readOnly = true;
          default = "${config.test.subdomain}.${config.test.domain}";
        };
        hasSSL = mkOption {
          type = bool;
          default = false;
        };
        proto = mkOption {
          type = str;
          readOnly = true;
          default = if config.test.hasSSL then "https" else "http";
        };
        proto_fqdn = mkOption {
          type = str;
          readOnly = true;
          default = "${config.test.proto}://${config.test.fqdn}";
        };
      };
      imports = [
        baseImports
        ../modules/blocks/hardcodedsecret.nix
        ../modules/blocks/nginx.nix
      ];
      config = lib.mkMerge [
        {
          # HTTP(s) server port.
          networking.firewall.allowedTCPPorts = [
            80
            443
          ];
          shb.nginx.insecureAccessLogWithRequestBody = true;

          # Tests that enable PostgreSQL use an explicit, stable major version.
          shb.postgresql.version = 18;

          networking.hosts = {
            "192.168.1.2" = [
              config.test.fqdn
              "auth.${config.test.domain}"
            ];
          };
        }
      ];
    };

  clientLoginModule =
    { config, pkgs, ... }:
    let
      cfg = config.test.login;
    in
    {
      options.test.login = {
        browser = mkOption {
          type = enum [
            "firefox"
            "chromium"
            "webkit"
          ];
          default = "firefox";
        };
        usernameFieldLabelRegex = mkOption {
          type = str;
          default = "[Uu]sername";
        };
        usernameFieldSelector = mkOption {
          type = str;
          default = "get_by_label(re.compile('${cfg.usernameFieldLabelRegex}'))";
        };
        passwordFieldLabelRegex = mkOption {
          type = str;
          default = "[Pp]assword";
        };
        passwordFieldSelector = mkOption {
          type = str;
          default = "get_by_label(re.compile('${cfg.passwordFieldLabelRegex}'))";
        };
        loginButtonNameRegex = mkOption {
          type = str;
          default = "[Ll]ogin";
        };
        loginButtonSelector = mkOption {
          type = str;
          default = ''get_by_role("button", name=re.compile('${cfg.loginButtonNameRegex}'))'';
        };
        loginSpawnsNewPage = mkOption {
          type = bool;
          default = false;
        };
        testLoginWith = mkOption {
          type = listOf (submodule {
            options = {
              username = mkOption {
                type = nullOr str;
                default = null;
              };
              password = mkOption {
                type = nullOr str;
                default = null;
              };
              beforeHook = mkOption {
                type = str;
                default = "";
              };
              nextPageExpect = mkOption {
                type = listOf str;
              };
            };
          });
        };
        startUrl = mkOption {
          type = str;
          default = "http://${config.test.fqdn}";
        };
        beforeHook = mkOption {
          type = str;
          default = "";
        };
      };
      config = {
        networking.hosts = {
          "192.168.1.2" = [
            config.test.fqdn
            "auth.${config.test.domain}"
          ];
        };

        environment.variables = {
          PLAYWRIGHT_BROWSERS_PATH = pkgs.playwright-driver.browsers;
        };

        environment.systemPackages = [
          (pkgs.writers.writePython3Bin "login_playwright"
            {
              libraries = [ pkgs.python3Packages.playwright ];
              flakeIgnore = [
                "F401"
                "E501"
              ];
            }
            (
              let
                testCfg = pkgs.writeText "users.json" (builtins.toJSON cfg);
              in
              ''
                import json
                import re
                import sys
                from playwright.sync_api import expect
                from playwright.sync_api import sync_playwright


                browsers = {
                    "chromium": {'args': ["--headless", "--disable-gpu"], 'channel': 'chromium'},
                    "firefox": {'args': ["--reporter", "html"]},
                    "webkit": {},
                }

                with open("${testCfg}") as f:
                    testCfg = json.load(f)
                    print("Test configuration:")
                    print(json.dumps(testCfg, indent=2))

                browser_name = testCfg['browser']
                browser_args = browsers.get(browser_name)
                print(f"Running test on {browser_name} {' '.join(browser_args)}")

                with sync_playwright() as p:
                    browser = getattr(p, browser_name).launch(**browser_args)

                    for i, u in enumerate(testCfg["testLoginWith"]):
                        print(f"Testing for user {u['username']} and password {u['password']}")

                        context = browser.new_context(ignore_https_errors=True)
                        context.set_default_navigation_timeout(2 * 60 * 1000)
                        context.tracing.start(screenshots=True, snapshots=True, sources=True)
                        try:
                            page = context.new_page()
                            # This is used to debug frame changes.
                            # Frame changes or popup are somewhat handled with the expect_page() call later.
                            page.on("framenavigated", lambda frame: print("NAV:", frame.url))
                            page.on("frameattached", lambda frame: print("ATTACHED:", frame.url))
                            page.on("framedetached", lambda frame: print("DETACHED:", frame.url))

                            print(f"Going to {testCfg['startUrl']}")
                            page.goto(testCfg['startUrl'])

                            if testCfg.get("beforeHook") is not None:
                                if testCfg['loginSpawnsNewPage']:
                                    print("Login spawns new page")
                                    # The with clause handles window.open() or <a target="_blank">.
                                    with context.expect_page() as p:
                                        exec(testCfg.get("beforeHook"))
                                    page = p.value
                                else:
                                    exec(testCfg.get("beforeHook"))

                            if u['beforeHook'] is not None:
                                exec(u['beforeHook'])

                            if u['username'] is not None:
                                print(f"Filling field username with {u['username']}")
                                page.${cfg.usernameFieldSelector}.fill(u['username'])
                            if u['password'] is not None:
                                print(f"Filling field password with {u['password']}")
                                page.${cfg.passwordFieldSelector}.fill(u['password'])

                            # Assumes we don't need to login, so skip this.
                            if u['username'] is not None or u['password'] is not None:
                                print("Clicking login button")
                                page.${cfg.loginButtonSelector}.click()

                            for line in u['nextPageExpect']:
                                print(f"Running: {line}")
                                print(f"Page has title: {page.title()}")
                                exec(line)
                        finally:
                            print(f'Saving trace at trace/{i}.zip')
                            context.tracing.stop(path=f"trace/{i}.zip")

                    browser.close()
              ''
            )
          )
        ];
      };
    };

  backup =
    backupOption:
    { config, ... }:
    {
      imports = [
        ../modules/blocks/restic.nix
      ];
      shb.restic.instances."testinstance" = {
        request = backupOption.request;
        settings = {
          enable = true;
          passphrase.result = config.shb.hardcodedsecret.backupPassphrase.result;
          repository = {
            path = "/opt/repos/A";
            timerConfig = {
              OnCalendar = "00:00:00";
              RandomizedDelaySec = "5h";
            };
          };
        };
      };
      shb.hardcodedsecret.backupPassphrase = {
        request = config.shb.restic.instances."testinstance".settings.passphrase.request;
        settings.content = "PassPhrase";
      };
    };

  certs =
    { config, ... }:
    {
      imports = [
        ../modules/blocks/ssl.nix
      ];

      shb.certs = {
        cas.selfsigned.myca = {
          name = "My CA";
        };
        certs.selfsigned = {
          n = {
            ca = config.shb.certs.cas.selfsigned.myca;
            domain = "*.${config.test.domain}";
            group = "nginx";
          };
        };
      };

      systemd.services.nginx.after = [ config.shb.certs.certs.selfsigned.n.systemdService ];
      systemd.services.nginx.requires = [ config.shb.certs.certs.selfsigned.n.systemdService ];
    };

  ldap =
    { config, pkgs, ... }:
    {
      imports = [
        ../modules/blocks/lldap.nix
      ];

      networking.hosts = {
        "127.0.0.1" = [ "ldap.${config.test.domain}" ];
      };

      shb.hardcodedsecret.ldapUserPassword = {
        request = config.shb.lldap.ldapUserPassword.request;
        settings.content = "ldapUserPassword";
      };
      shb.hardcodedsecret.jwtSecret = {
        request = config.shb.lldap.jwtSecret.request;
        settings.content = "jwtSecrets";
      };

      shb.hardcodedsecret.alice = {
        request = config.shb.lldap.ensureUsers.alice.password.request;
        settings.content = "AlicePassword";
      };
      shb.hardcodedsecret.bob = {
        request = config.shb.lldap.ensureUsers.bob.password.request;
        settings.content = "BobPassword";
      };
      shb.hardcodedsecret.charlie = {
        request = config.shb.lldap.ensureUsers.charlie.password.request;
        settings.content = "CharliePassword";
      };

      shb.lldap = {
        enable = true;
        inherit (config.test) domain;
        subdomain = "ldap";
        ldapPort = 3890;
        webUIListenPort = 17170;
        dcdomain = "dc=example,dc=com";
        ldapUserPassword.result = config.shb.hardcodedsecret.ldapUserPassword.result;
        jwtSecret.result = config.shb.hardcodedsecret.jwtSecret.result;
        debug = false; # Enable this if needed, but beware it is _very_ verbose.

        ensureUsers = {
          alice = {
            email = "alice@example.com";
            # Display name is required by at least home-assistant.
            displayName = "Alice Alice";
            groups = [ "user_group" ];
            password.result = config.shb.hardcodedsecret.alice.result;
          };
          bob = {
            email = "bob@example.com";
            displayName = "Bob Bob";
            # Purposely not adding bob to the user_group
            # so we can make sure users only part admins
            # can also login normally.
            groups = [ "admin_group" ];
            password.result = config.shb.hardcodedsecret.bob.result;
          };
          charlie = {
            email = "charlie@example.com";
            displayName = "Charlie Charlie";
            groups = [ "other_group" ];
            password.result = config.shb.hardcodedsecret.charlie.result;
          };
        };

        ensureGroups = {
          user_group = { };
          admin_group = { };
          other_group = { };
        };
      };
    };

  sso =
    ssl:
    { config, pkgs, ... }:
    {
      imports = [
        ../modules/blocks/authelia.nix
      ];

      networking.hosts = {
        "127.0.0.1" = [ "${config.shb.authelia.subdomain}.${config.shb.authelia.domain}" ];
      };

      shb.authelia = {
        enable = true;
        inherit (config.test) domain;
        subdomain = "auth";
        ssl = config.shb.certs.certs.selfsigned.n;
        debug = true;

        ldapHostname = "127.0.0.1";
        ldapPort = config.shb.lldap.ldapPort;
        dcdomain = config.shb.lldap.dcdomain;

        secrets = {
          jwtSecret.result = config.shb.hardcodedsecret.autheliaJwtSecret.result;
          ldapAdminPassword.result = config.shb.hardcodedsecret.ldapAdminPassword.result;
          sessionSecret.result = config.shb.hardcodedsecret.sessionSecret.result;
          storageEncryptionKey.result = config.shb.hardcodedsecret.storageEncryptionKey.result;
          identityProvidersOIDCHMACSecret.result =
            config.shb.hardcodedsecret.identityProvidersOIDCHMACSecret.result;
          identityProvidersOIDCIssuerPrivateKey.result =
            config.shb.hardcodedsecret.identityProvidersOIDCIssuerPrivateKey.result;
        };
      };

      shb.hardcodedsecret.autheliaJwtSecret = {
        request = config.shb.authelia.secrets.jwtSecret.request;
        settings.content = "jwtSecret";
      };
      shb.hardcodedsecret.ldapAdminPassword = {
        request = config.shb.authelia.secrets.ldapAdminPassword.request;
        settings.content = "ldapUserPassword";
      };
      shb.hardcodedsecret.sessionSecret = {
        request = config.shb.authelia.secrets.sessionSecret.request;
        settings.content = "sessionSecret";
      };
      shb.hardcodedsecret.storageEncryptionKey = {
        request = config.shb.authelia.secrets.storageEncryptionKey.request;
        settings.content = "storageEncryptionKey";
      };
      shb.hardcodedsecret.identityProvidersOIDCHMACSecret = {
        request = config.shb.authelia.secrets.identityProvidersOIDCHMACSecret.request;
        settings.content = "identityProvidersOIDCHMACSecret";
      };
      shb.hardcodedsecret.identityProvidersOIDCIssuerPrivateKey = {
        request = config.shb.authelia.secrets.identityProvidersOIDCIssuerPrivateKey.request;
        settings.source =
          (pkgs.runCommand "gen-private-key" { } ''
            mkdir $out
            ${pkgs.openssl}/bin/openssl genrsa -out $out/private.pem 4096
          '')
          + "/private.pem";
      };
    };

}
