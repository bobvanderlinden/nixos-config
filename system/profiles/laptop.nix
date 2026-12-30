{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
{
  imports = [
    ../modules/greetd-autologin-keyring.nix
    ../modules/wireguard.nix
  ];

  # Allow opening a shell during boot.
  # systemd.additionalUpstreamSystemUnits = ["debug-shell.service"];

  time.timeZone = "Europe/Amsterdam";

  suites.single-user.enable = true;

  # Show the content difference for unmanaged files that block Home Manager,
  # but leave them untouched and keep activation failed.
  home-manager.backupCommand = pkgs.writeShellScript "home-manager-show-collision-diff" ''
    echo "Home Manager would replace $1 with $2:" >&2
    diff --unified --label "existing:$1" --label "managed:$2" "$1" "$2" || true
    exit 1
  '';

  boot.loader.systemd-boot.configurationLimit = 5;
  boot.plymouth.enable = true;
  boot.consoleLogLevel = 3;
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.kernelParams = [
    "quiet"
    "udev.log_priority=3"
    "plymouth.use-simpledrm"
    "plymouth.boot-log=/dev/null"
  ];
  boot.loader.timeout = 0;
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # Prefer keeping inactive pages in RAM/zram over writing them to disk swap.
  boot.kernel.sysctl."vm.swappiness" = 10;
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 100;
  };

  # Prefer suspend-then-hibernate for idle sleep once hibernation is configured.
  # The enlarged LVM swap partition is the resume device. HibernateDelaySec only
  # starts counting after AC power is disconnected.
  systemd.sleep.settings.Sleep = {
    AllowHibernation = true;
    AllowSuspendThenHibernate = true;
    AllowHybridSleep = true;
    HibernateDelaySec = "2h";
    HibernateOnACPower = "no";
  };

  # "sleep" uses suspend-then-hibernate and falls back to suspend when hibernation
  # is unavailable.
  services.logind.settings.Login = {
    HandlePowerKey = "sleep";
    HandleLidSwitch = "sleep";
  };

  programs.nix-ld.enable = true;
  programs.ydotool = {
    enable = true;
    group = "input";
  };

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  programs.mtr.enable = true;
  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  # Smartcard daemon for Yubikey
  services.pcscd.enable = true;

  security.wrappers.pkexec = {
    enable = lib.mkForce true;
    source = "${pkgs.polkit}/bin/pkexec";
    owner = "root";
    group = "root";
    setuid = true;
  };

  # On my desktop I don't want to run into file limitations.
  # Using vite with a large project made Chromium reach the
  # limit, resulting in weird behaviour without proper errors. Never again.
  security.pam.loginLimits = [
    {
      domain = "*";
      type = "soft";
      item = "nofile";
      value = "-1";
    }
    {
      domain = "*";
      type = "hard";
      item = "nofile";
      value = "-1";
    }
  ];

  hardware.bluetooth = {
    enable = true;
    settings = {
      General = {
        # To enable BlueZ Battery Provider
        Experimental = true;
      };
    };
  };
  services.blueman.enable = true;

  hardware.logitech.wireless.enable = true;
  programs.solaar.enable = true;

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [ nvidia-vaapi-driver ];
  };

  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
  };

  networking = {
    firewall.enable = true;

    networkmanager = {
      enable = true;
      plugins = with pkgs; [ networkmanager-openvpn ];
    };
  };
  services.resolved.enable = true;
  programs.openvpn3.enable = true;

  fonts = {
    fontDir.enable = true;
    fontconfig = {
      enable = true;
      defaultFonts = {
        monospace = [ "SauceCodePro Nerd Font" ];
      };
    };
    packages =
      with pkgs;
      [
        corefonts # Microsoft free fonts
        noto-fonts
        noto-fonts-color-emoji
      ]
      ++ (with nerd-fonts; [
        sauce-code-pro
      ]);
  };

  environment.systemPackages = with pkgs; [
    bash
    moreutils # sponge...
    unzip
    vim
    wget
    efibootmgr

    # Networking tools
    inetutils # hostname ping ifconfig...
    dnsutils # dig nslookup...
    iproute2 # ip, bridge
    iw
    wirelesstools # iwconfig

    usbutils # lsusb

    sbctl

    android-tools
  ];

  # Use experimental nsncd. See https://flokli.de/posts/2022-11-18-nsncd/
  services.nscd.enableNsncd = true;

  services.acpid.enable = true;
  services.fwupd = {
    enable = true;
    uefiCapsuleSettings = {
      EnableEfiDebugging = true;
    };
  };
  security.polkit.enable = true;
  services.upower = {
    enable = true;
    criticalPowerAction = "Hibernate";
    percentageAction = 5;
    percentageCritical = 10;
    timeAction = 15 * 60;
  };
  services.tlp = {
    enable = true;
    settings = {
      # Reduce power consumption and fan noise on AC power
      # Source: https://linrunner.de/tlp/support/optimizing.html#reduce-power-consumption-fan-noise-on-ac-power

      # CPU frequency scaling
      CPU_SCALING_GOVERNOR_ON_AC = "powersave";
      CPU_SCALING_GOVERNOR_ON_BAT = "powersave";

      # CPU energy performance preference
      CPU_ENERGY_PERF_POLICY_ON_AC = "power";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "power";

      # CPU boost
      CPU_BOOST_ON_AC = 0;
      CPU_BOOST_ON_BAT = 0;

      # CPU HWP dynamic boost
      CPU_HWP_DYN_BOOST_ON_AC = 0;

      # Avoid iGPU clock ramp-up stutter when opening GPU-heavy overlays.
      # https://wiki.hypr.land/Configuring/Advanced-and-Cool/Performance/#low-fpsstutterfps-drops-on-intel-igpu-with-tlp-mainly-laptops
      INTEL_GPU_MIN_FREQ_ON_AC = 500;
      CPU_HWP_DYN_BOOST_ON_BAT = 0;

      # Platform profile
      PLATFORM_PROFILE_ON_AC = "low-power";
      PLATFORM_PROFILE_ON_BAT = "low-power";

      # PCIe Active State Power Management
      PCIE_ASPM_ON_AC = "powersupersave";
      PCIE_ASPM_ON_BAT = "powersupersave";

      # Runtime power management
      RUNTIME_PM_ON_AC = "auto";
      RUNTIME_PM_ON_BAT = "auto";

      # WiFi power saving
      WIFI_PWR_ON_AC = "on";
      WIFI_PWR_ON_BAT = "on";
    };
  };
  services.earlyoom.enable = true;

  # Set permissions for RTL2832 USB dongle to use with urh.
  hardware.rtl-sdr.enable = true;

  services.udev.extraRules = ''
    # Thunderbolt
    # Always authorize thunderbolt connections when they are plugged in.
    # This is to make sure the USB hub of Thunderbolt is working.
    ACTION=="add", SUBSYSTEM=="thunderbolt", ATTR{authorized}=="0", ATTR{authorized}="1"

    # Saleae Logic Analyzer
    SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="0925", ATTR{idProduct}=="3881", MODE="0666"
    SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="21a9", ATTR{idProduct}=="1001", MODE="0666"

    # Arduino
    SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="2341", ATTR{idProduct}=="0043", MODE="0666", SYMLINK+="arduino"
    SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", MODE="0664", GROUP="uucp"
    SUBSYSTEM=="tty", ATTRS{idVendor}=="2341", ATTRS{idProduct}=="0043", MODE="0660", SYMLINK+="ttyArduinoUno"
    SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ATTRS{idProduct}=="7523", MODE="0660", SYMLINK+="ttyArduinoNano2"
    SUBSYSTEM=="tty", ATTRS{idVendor}=="0403", ATTRS{idProduct}=="6001", MODE="0660", SYMLINK+="ttyArduinoNano"

    # For OVR
    KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="2833", TAG+="uaccess"

    # For OpenHMD
    SUBSYSTEM=="usb", ATTRS{idVendor}=="2833", TAG+="uaccess"

    # Allow wheel users to access all USB drives.
    SUBSYSTEMS=="usb|mmc", ENV{DEVTYPE}=="disk", MODE="0660", GROUP="wheel"
  '';

  services.locate = {
    enable = true;
    pruneNames = [ ];
  };
  services.openssh.enable = false;

  # No need for printing atm.
  # services.printing = {
  #   enable = true;
  #   drivers = with pkgs; [ gutenprint splix cups-bjnp ];
  # };

  services.avahi = {
    enable = true;
    settings.server.browse-domains = [ ];

    # Seems to be causing trouble/slowness when resolving hosts
    #nssmdns = true;

    settings.publish.disable-publishing = true;
  };

  location = {
    # https://github.com/jonls/redshift/issues/318.
    # provider = "geoclue2";
    provider = "manual";
    latitude = 51.974882858758626;
    longitude = 5.9115896491034565;
  };

  programs.hyprland = {
    enable = true;
    withUWSM = true;
  };
  services.displayManager.regreet.enable = true;

  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = "${pkgs.dbus}/bin/dbus-run-session ${lib.getExe pkgs.cage} -s -d -- ${lib.getExe config.services.displayManager.regreet.package}";
        user = "greeter";
      };
      initial_session = {
        command = "${lib.getExe config.programs.uwsm.package} start -e -D Hyprland hyprland.desktop";
        user = config.suites.single-user.user;
      };
    };
  };
  services.systemd-lock-handler.enable = true;
  services.greetd.autologinKeyring.enable = true;

  # Hyprlock uses fprintd directly. Keep PAM from claiming the same reader.
  security.pam.services.hyprlock.fprintAuth = false;

  programs.fish.enable = true;
  programs.bash.completion.enable = true;
  programs.tmux.enable = true;

  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    polkitPolicyOwners = [ config.suites.single-user.user ];
  };

  services.flatpak.enable = true;

  # Thunar file manager support
  services.gvfs.enable = true; # For trash, mounting remote filesystems, etc.
  services.tumbler.enable = true; # For thumbnail generation

  # virtualisation.virtualbox.host.enable = true;
  virtualisation.docker = {
    enable = false;
    rootless = {
      enable = true;
      setSocketVariable = true;
      # Keep Docker IPv6 aligned with the host, using the existing bridge subnet.
      daemon.settings = lib.mkIf config.networking.enableIPv6 {
        ipv6 = true;
        "fixed-cidr-v6" = "fd00::/80";
      };
    };
  };

  networking.wireguardNmProfile.enable = true;

  users.defaultUserShell = pkgs.fish;

  nixpkgs.config.allowUnfree = true;

  documentation.man.cache.enable = false;
  documentation.nixos.enable = false;

  # system.replaceRuntimeDependencies = [
  #   ({
  #     original = pkgs.xz;
  #     replacement = pkgs.xz.overrideAttrs (oldAttrs: {
  #       src = pkgs.fetchurl {
  #         url = "mirror://sourceforge/lzmautils/xz-5.4.6.tar.bz2";
  #         sha256 = "sha256-kThRsnTo4dMXgeyUnxwj6NvPDs9uc6JDbcIXad0+b0k=";
  #       };
  #     });
  #   })
  # ];

  nix = {
    registry.nixpkgs.flake = inputs.nixpkgs;

    settings = {
      # Source: https://github.com/NixOS/nix/issues/11728
      download-buffer-size = 524288000;

      sandbox = true;
      trusted-users = [ "root" ];
      substituters = [ "https://cache.nixos.org" ];
      # Configure caches in the daemon, not through restricted flake client settings.
      extra-substituters = [
        "https://install.determinate.systems"
        "https://cache.numtide.com"
        "https://nixos-raspberrypi.cachix.org"
      ];
      extra-trusted-public-keys = [
        "cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
        "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
      ];
      extra-experimental-features = [
        "nix-command"
        "flakes"
        # Bug in Determinate-Nix: https://github.com/cachix/devenv/issues/2364
        # "ca-derivations"
      ];
      auto-optimise-store = true;
      log-lines = 100;
      warn-dirty = false;
      eval-cache = true;
      lint-url-literals = "fatal";
    };
  };

  # Determinate Nixd manages garbage collection continuously. Do not enable
  # Nix's periodic collector alongside it. It never removes old generations
  # though, and those keep their store paths alive, so expire them here.
  systemd.services.nix-expire-generations = {
    description = "Delete NixOS generations older than 30 days";
    startAt = "weekly";
    serviceConfig.Type = "oneshot";
    script = ''
      for profile in /nix/var/nix/profiles/system /nix/var/nix/profiles/default; do
        if [ -L "$profile" ]; then
          ${config.nix.package}/bin/nix-env --profile "$profile" --delete-generations 30d
        fi
      done
    '';
  };
  systemd.timers.nix-expire-generations.timerConfig.Persistent = true;
  systemd.user.services.nix-expire-generations = {
    description = "Delete Home Manager and user profile generations older than 30 days";
    startAt = "weekly";
    serviceConfig.Type = "oneshot";
    script = ''
      for name in home-manager profile; do
        profile="$HOME/.local/state/nix/profiles/$name"
        if [ -L "$profile" ]; then
          ${config.nix.package}/bin/nix-env --profile "$profile" --delete-generations 30d
        fi
      done
    '';
  };
  systemd.user.timers.nix-expire-generations.timerConfig.Persistent = true;

  # Keep online discard disabled (the default) and trim periodically instead.
  # Skipping small extents prevents a GC from issuing excessive discard requests.
  systemd.services.fstrim.serviceConfig.ExecStart = lib.mkForce [
    ""
    "${pkgs.util-linux}/sbin/fstrim --listed-in /etc/fstab:/proc/self/mountinfo --verbose --quiet-unsupported --minimum 1M"
  ];

  programs.nh = {
    enable = true;
  };

  system.autoUpgrade = {
    enable = false;
    flake = "/home/bob.vanderlinden/projects/bobvanderlinden/nixos-config";
    flags = [
      "--update-input"
      "nixpkgs"
      "--commit-lock-file"
    ];
    dates = "17:30";
  };

  programs.localsend = {
    enable = true;
  };
}
