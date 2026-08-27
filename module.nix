flake:
{ config, lib, pkgs, ... }:
let
  inherit (lib) mkEnableOption mkOption mkIf mkMerge types;

  package = flake.packages.${pkgs.stdenv.hostPlatform.system}.default;
  packageName = package.name;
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

      after = [ "network.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ cfg.package toml-config ];
      path = [ cfg.package ];

      serviceConfig = {
        User = cfg.user;
        Group = cfg.group;
        Restart = "always";

        ExecStart = "${lib.getBin cfg.package}/bin/Sygnal -c ${toml-config}";

        ExecReload = "${pkgs.coreutils}/bin/kill -s HUP $MAINPID";

        StateDirectory = cfg.user;
        # StateDirectoryMode = "0770";

        CapabilityBoundingSet = [ "AF_NETLINK" "AF_INET" "AF_INET6" ];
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
        RestrictAddressFamilies =
          [ "AF_NETLINK" "AF_INET" "AF_INET6" "AF_UNIX" ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter =
          [ "@system-service" "~@privileged" "~@resources" "@pkey" ];
        # UMask = "0027";
      };
    };
  };

  # # --- FCM (Google Cloud Messaging v1) ---
  # [apps."com.example.android"]
  # type = "gcm"
  # project_id = "my-firebase-project"
  # service_account_file = "/path/to/service-account.json"
  # # inflight_request_limit = 512  # optional

  # # --- APNs (Apple Push Notification service) ---
  # [apps."com.example.ios"]
  # type = "apns"
  # key_file = "/path/to/apns-key.p8"
  # key_id = "ABCD1234EF"
  # team_id = "TEAMID1234"
  # bundle_id = "com.example.ios"
  # sandbox = false
  # # inflight_request_limit = 512  # optional

  # # --- Web Push ---
  # [apps."com.example.web"]
  # type = "webpush"
  # vapid_private_key = "your-base64url-encoded-private-key"
  # vapid_public_key = "your-base64url-encoded-public-key"
  # # inflight_request_limit = 512  # optional

  toml = pkgs.formats.toml { };

  toml-config = toml.generate "config.toml" {
    port = cfg.port;
    # # --- FCM (Google Cloud Messaging v1) ---
    apps."${cfg.fcm.appId}" = {
      type = "gcm";
      project_id = cfg.fcm.projectId;
      service_account_file = cfg.fcm.accFile;
      inflight_request_limit = 512;
    };
    # # --- APNs (Apple Push Notification service) ---
    apps."${cfg.apns.appId}" = {
      type = "apns";
      key_file = cfg.apns.key_file;
      key_id = cfg.apns.key_id;
      team_id = cfg.apns.team_id;
      bundle_id = cfg.apns.bundle_id;
      sandbox = cfg.apns.sandbox;
    };
    # # --- Web Push ---
    apps."${cfg.web-push.appId}" = {
      type = "webpush";
      vapid_private_key = cfg.web-push.vapid_private_key;
      vapid_public_key = cfg.web-push.vapid_public_key;
      inflight_request_limit = 512;
    };

  };

in {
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
        default = 8432;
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

      # FCM (Google Cloud Messaging v1)
      fcm = {
        accFile = mkOption {
          type = types.str;
          default = "/acc.json";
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
      };

      # APNs (Apple Push Notification service)
      apns = {

        appId = mkOption {
          type = types.str;
          default = "com.example.ios";
          description = "App id for working sygnal push-gateway";
        };

        key_file = mkOption {
          type = types.str;
          default = "/path/to/apns-key.p8";
          description = mdDoc ''
            The path for needed informations for sygnal
          '';
        };

        key_id = mkOption {
          type = types.str;
          default = "ABCD1234EF";
          description = "key_id for working sygnal push-gateway";
        };

        team_id = mkOption {
          type = types.str;
          default = "TEAMID1234";
          description = "team_id for working sygnal push-gateway";
        };

        bundle_id = mkOption {
          type = types.str;
          default = "com.example.ios";
          description = "bundle_id for working sygnal push-gateway";
        };

        sandbox = mkOption {
          type = types.bool;
          default = false;
          description = "";

        };

      };

      # Web Push
      web-push = {

        appId = mkOption {
          type = types.str;
          default = "com.example.web";
          description = "App id for working sygnal push-gateway";
        };

        vapid_private_key = mkOption {
          type = types.str;
          default = "your-base64url-encoded-private-key";
          description = mdDoc ''
            The path for needed informations for sygnal
          '';
        };

        vapid_public_key = mkOption {
          type = types.str;
          default = "your-base64url-encoded-public-key";
          description = mdDoc ''
            The path for needed informations for sygnal
          '';
        };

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
  config = mkMerge [ service ];
}
