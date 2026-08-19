flake:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkOption
    mkIf
    mkMerge
    types
    ;

  package = flake.packages.${pkgs.stdenv.hostPlatform.system}.server;
  packageName = package.pname;
  cfg = config.services.${packageName};

  service = mkIf cfg.enable {
    users.users.${cfg.user} = {
      description = "sygnal user";
      isSystemUser = true;
      group = cfg.group;
      useDefaultShell = true;
    };

    users.groups.${cfg.group} = { };

    systemd.targets."sygnal" = { };

    systemd.services.sygnal = {
      description = "Welcome to sygnal";

      after = [
        "network.target"
      ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [
        cfg.package
        toml-config
      ];
      path = [ cfg.package ];

      serviceConfig = {
        User = cfg.user;
        Group = cfg.group;
        Restart = "always";

        ExecStart = "${lib.getBin package}/bin/${packageName} -c ${toml-config}";
        ExecReload = "${pkgs.coreutils}/bin/kill -s HUP $MAINPID";

        StateDirectory = cfg.user;
        # StateDirectoryMode = "0770";

        ReadWritePaths = [
          cfg.accFile
        ];

        CapabilityBoundingSet = [
          "AF_NETLINK"
          "AF_INET"
          "AF_INET6"
        ];
        DeviceAllow = [ "/dev/stdin r" ];
        DevicePolicy = "strict";
        # IPAddressAllow = "localhost";
        LockPersonality = true;
        PrivateDevices = true;
        PrivateTmp = true;
        PrivateUsers = false;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        ReadOnlyPaths = [ "/" ];
        RemoveIPC = true;
        RestrictAddressFamilies = [
          "AF_NETLINK"
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
          "~@resources"
          "@pkey"
        ];
        # UMask = "0027";
      };
    };
  };

  toml = pkgs.formats.toml { };

  toml-config = toml.generate "config.toml" {
    port = cfg.port;

    apps."${cfg.appIp}" = {
      type = "gcm";
      project_id = cfg.projectId;
      service_account_file = cfg.accFile;
      inflight_request_limit = 512;
    };
  };

in
{
  options = with lib; {
    services.sygnal = {
      enable = mkEnableOption ''
        ${packageName} running.
      '';

      host = mkOption {
        type = types.str;
        default = "127.0.0.1";
        description = "Hostname for sygnal to bind";
      };

      port = mkOption {
        type = types.int;
        default = 4242;
        description = "Port to use for passing over proxy";
      };

      user = mkOption {
        type = types.str;
        default = "sygnal";
        description = "User for running system + access keys";
      };

      group = mkOption {
        type = types.str;
        default = "sygnal";
        description = "Group for running system + acess keys";
      };

      accFile = mkOption {
        type = types.str;
        # default = "/var/lib/sygnal";
        description = mdDoc ''
          The path for needed informations for sygnal
        '';
      };

      appId = mkOption {
        type = types.str;
        default = "com.example.app";
        description = "App id for working sygnal push-gateway";
      };

      projectId = mkOption {
        type = types.str;
        default = "my-project-id";
        description = "Project id for working sygnal push-gateway";
      };

      package = mkOption {
        type = types.package;
        default = package;
        description = ''
          Compiled sygnal package to use with the service.
        '';
      };
    };
  };
  config = mkMerge [
    service
  ];
}



# host - need to add in haskell code
