{ pkgs, ... }:
let
  evalMonitoring =
    extra:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      modules = [
        ../../modules/blocks/monitoring.nix
        {
          shb.monitoring = {
            enable = true;
            subdomain = "g";
            domain = "example.com";
            contactPoints = [ "me@example.com" ];
            scrutiny.enable = false;
            adminPassword.result.path = "/run/secrets/monitoring/admin_password";
            secretKey.result.path = "/run/secrets/monitoring/secret_key";
          };
          shb.postgresql.version = 18;
        }
        extra
      ];
    }).config;

  scrapeJobNames = config: map (job: job.job_name) config.services.prometheus.scrapeConfigs;
in
{
  testMonitoringSmartctlEnabledByDefault = {
    expected = {
      exporter = true;
      service = true;
      jobs = [
        "node"
        "zfs"
        "prometheus_internal"
        "systemd"
        "smartctl"
        "nginx"
        "cadvisor"
      ];
    };
    expr =
      let
        config = evalMonitoring { };
      in
      {
        exporter = config.services.prometheus.exporters.smartctl.enable;
        service = config.systemd.services ? prometheus-smartctl-exporter;
        jobs = scrapeJobNames config;
      };
  };

  testMonitoringSmartctlDisabled = {
    expected = {
      exporter = false;
      service = false;
      jobs = [
        "node"
        "zfs"
        "prometheus_internal"
        "systemd"
        "nginx"
        "cadvisor"
      ];
    };
    expr =
      let
        config = evalMonitoring {
          shb.monitoring.smartctl.enable = false;
        };
      in
      {
        exporter = config.services.prometheus.exporters.smartctl.enable;
        service = config.systemd.services ? prometheus-smartctl-exporter;
        jobs = scrapeJobNames config;
      };
  };
}
