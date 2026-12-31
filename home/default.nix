{
  pkgs,
  config,
  lib,
  collectNixModules,
  inputs,
  osConfig,
  ...
}:
let
  inherit (lib) mapAttrsToList;

  iets = inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.static;
  determinate-nix = pkgs.writeShellScriptBin "determinate-nix" ''
    exec ${lib.getExe' osConfig.nix.package "nix"} "$@"
  '';

  backgroundColor = "1a1b26";
  wallpaperSvg = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/NixOS/nixos-artwork/4ad062cee62116f6055e2876e9638e7bb399d219/logo/nix-snowflake-colours.svg";
    hash = "sha256-43taHBHoFJbp1GrwSQiVGtprq6pBbWcKquSTTM6RLrI=";
  };
  wallpaperPng = pkgs.runCommand "nix-snowflake.png" { } ''
    ${pkgs.resvg}/bin/resvg ${wallpaperSvg} $out
  '';

  editor = pkgs.writeShellScriptBin "editor" ''
    code "$@" > /dev/null 2>&1 &
    disown
  '';

  terminal = pkgs.writeShellScriptBin "terminal" ''
    window_class="com.mitchellh.ghostty.w$$_r''${RANDOM}"

    if [[ $# -eq 0 ]]; then
      HYPR_WINDOW_CLASS="$window_class" \
        ghostty --class="$window_class" --working-directory="$PWD" > /dev/null 2>&1 &
    else
      command="shell:exec"
      for argument in "$@"; do
        printf -v quoted_argument ' %q' "$argument"
        command+="$quoted_argument"
      done
      HYPR_WINDOW_CLASS="$window_class" \
        ghostty --class="$window_class" --working-directory="$PWD" --command="$command" > /dev/null 2>&1 &
    fi
    disown
  '';

  reassign-workspace = pkgs.writeShellScriptBin "reassign-workspace" ''
    target=$1
    current=$(${lib.getExe' pkgs.hyprland "hyprctl"} activeworkspace -j | ${lib.getExe pkgs.jq} --raw-output '.id')
    ${lib.getExe' pkgs.hyprland "hyprctl"} clients -j \
      | ${lib.getExe pkgs.jq} --raw-output --argjson current "$current" \
          '.[] | select(.workspace.id == $current) | .address' \
      | while read -r address; do
          ${lib.getExe' pkgs.hyprland "hyprctl"} dispatch "hl.dsp.window.move({ workspace = \"$target\", window = \"address:$address\", silent = true })"
        done
    ${lib.getExe' pkgs.hyprland "hyprctl"} dispatch "hl.dsp.focus({ workspace = \"$target\" })"
  '';

  vscode-wrapper = pkgs.writeShellScriptBin "code" ''
    # Disable any custom node options that some projects might have.
    # These conflict with node inside vscode.
    export NODE_OPTIONS=""

    # Hyprland does not identify a desktop keyring to Electron. Use the
    # running GNOME Keyring through libsecret instead of VS Code's weaker
    # file-based encryption.
    #
    # Open files in the vscode instance on the current workspace.
    # Otherwise, open a new instance on the current workspace.
    exec ${lib.getExe pkgs.hypr-open} \
      --window-class code \
      --new-window-argument="--new-window" \
      -- \
      ${lib.getExe pkgs.vscode} \
      --password-store=gnome-libsecret \
      "$@" > /dev/null 2>&1
  '';

  # Open URLs in the chromium instance on the current workspace.
  # Otherwise, open a new instance on the current workspace.
  chromium-wrapper = pkgs.writeShellScriptBin "chromium" ''
    # Slack/Electron can launch the browser with CHROME_DESKTOP=slack.
    # Chromium uses CHROME_DESKTOP as its Wayland app_id, which makes
    # Hyprland see Chromium windows as Slack windows and apply Slack rules.
    export CHROME_DESKTOP=chromium-browser

    exec ${lib.getExe pkgs.hypr-open} \
      --window-class chromium-browser \
      --window-title-suffix=" - Chromium" \
      --new-window-argument="--new-window" \
      --passthrough-argument=--headless \
      --passthrough-argument=--remote-debugging-port \
      --passthrough-argument=--remote-debugging-pipe \
      --passthrough-argument=--user-data-dir \
      -- \
      ${lib.getExe config.programs.chromium.package} \
      "$@"
  '';

in
{
  imports = collectNixModules ./modules ++ [
    ./profiles/hypr
    ./profiles/quickshell
    ./profiles/wl-kbptr
    ./profiles/pi
    ./profiles/claude-code
    ./profiles/voice-transcription.nix
    ./profiles/t3code.nix
  ];
  config = {
    # UWSM owns the graphical session targets and Hyprland lifecycle.
    wayland.windowManager.hyprland.systemd.enable = false;

    home.packages = with pkgs; [
      # Development Tools
      iets
      determinate-nix
      nixfmt
      gdb
      nodejs
      clang
      jdk
      maven
      deno
      devenv
      devshell-init
      strace
      ltrace
      kubectl
      kubelogin
      k9s
      postgresql
      oauth2c
      oauth2cli
      datadog-pup
      azure-cli

      # Version Control
      hub
      gh-batch-merge
      gh-org-clone
      git-cola
      git-absorb
      git-revise
      hypr-exec
      hypr-monitor-place
      worktree
      worktree-clean
      agent-worktree
      new-agent
      agent
      agents-idle
      git-xargs
      git-pr-clean
      tig
      # jujutsu
      hunk
      tuicr

      # Text Processing & Search
      anonymize
      ripgrep
      fd
      sd
      q-text-as-data
      delta
      ast-grep
      xan

      # System Tools
      brightnessctl
      socat
      file
      qemu
      darkhttpd
      lsof
      bottom
      procs
      dua
      rom
      nh
      systemctl-wait
      adhoc

      # Network Tools
      nmap
      httpie
      xh
      nix-search-cli
      docker-compose
      docker-credential-helpers

      # File Management
      thunar
      xfconf
      xfce4-exo
      file-roller
      meld

      # Media & Graphics
      imagemagick
      vlc
      gimp3
      feh
      grim
      # ffmpeg-full
      ffmpegthumbnailer
      audacity
      inkscape

      # Desktop Environment
      pavucontrol
      lxappearance
      networkmanagerapplet
      dconf
      wl-clipboard-rs
      unisic
      hypr-notify

      # Security & Privacy
      bitwarden-desktop
      bitwarden-cli
      # bitwarden-cli-bio
      keepassxc
      gnupg
      seahorse

      # Communication & Collaboration
      slack
      (writeShellScriptBin "slack-cli" ''
        exec ${lib.getExe pkgs.slack-cli} "$@"
      '')
      zoom-us
      signal-desktop

      # Text Editors & IDEs
      helix
      (lib.hiPrio vscode-wrapper)
      editor
      terminal
      reassign-workspace
      (lib.hiPrio chromium-wrapper)

      # Productivity
      pomodoro
      libreoffice
      speedcrunch
      chatgpt-cli
      tuxedo
      vja
      # CLI Utilities
      entr
      xclip
      graphviz
      screen
      yq-go
      watchexec
      dust
      fx
      cachix
      ijq
      # nodePackages.zx
      xdg-utils
      nixpkgs-review
      tabiew
      t3code-desktop
      t3code-server
      vex-tui

      # Fonts
      liberation_ttf
      ttf-bitstream-vera

      # Misc
      coin
      patchelf
      home-manager
    ];

    programs.rofi = {
      enable = true;
      plugins = [
        pkgs.rofi-emoji
      ];
      theme =
        let
          rofi-themes-collection = pkgs.fetchFromGitHub {
            owner = "newmanls";
            repo = "rofi-themes-collection";
            rev = "ec731cef79d39fc7ae12ef2a70a2a0dd384f9730";
            hash = "sha256-96wSyOp++1nXomnl8rbX5vMzaqRhTi/N7FUq6y0ukS8=";
          };
        in
        "${rofi-themes-collection}/themes/rounded-blue-dark.rasi";
    };
    programs.hyprlock = {
      enable = true;
      settings = {
        background = {
          color = "rgba(${backgroundColor})";
        };
        image = {
          path = "${wallpaperPng}";
          size = 535;
          rounding = 0;
          border_size = 0;
        };
        input-field = {
          size = "500, 64";
          position = "0, -300";
          font_size = 24;
          font_color = "rgba(255, 255, 255, 0.8)";
          inner_color = "rgba(0, 0, 0, 0)";
          outer_color = "rgba(255, 255, 255, 0.1)";
          outline_thickness = 1;
        };
        label = {
          text = "$FPRINTPROMPT";
          position = "0, -350";
          halign = "center";
          valign = "center";
          font_family = "SauceCodePro Nerd Font";
          font_size = 24;
          color = "rgba(255, 255, 255, 0.8)";
        };
        auth.fingerprint.enabled = true;
        animations.enabled = false;
      };
    };

    systemd.user.services.hypridle-suspend = {
      Unit.Description = "Suspend after hypridle timeout once inhibitors clear";
      Service = {
        Type = "exec";
        ExecStart = pkgs.writeShellScript "hypridle-suspend" ''
          ${lib.getExe' pkgs.systemctl-wait "systemctl-wait"} suspend-then-hibernate --interval 10 \
            || ${lib.getExe' pkgs.systemctl-wait "systemctl-wait"} suspend --interval 10
        '';
      };
    };

    # Bitwarden writes this file with the store path of its unwrapped binary. That
    # pins an old version and skips the wrapper which keeps hibernation available.
    # A read-only directory stops Bitwarden from replacing the entry.
    xdg.autostart = {
      enable = true;
      readOnly = true;
      entries =
        let
          bitwarden = pkgs.makeDesktopItem {
            name = "bitwarden";
            desktopName = "Bitwarden";
            exec = "${lib.getExe' pkgs.bitwarden-desktop "bitwarden"} --autostart";
          };
        in
        [ "${bitwarden}/share/applications/bitwarden.desktop" ];
    };

    # Sleep before UPower's critical action at 5%, which powers off when hibernation
    # is unavailable. The timeout keeps a blocked request from putting the laptop to
    # sleep long after it was plugged in.
    services.batsignal = {
      enable = true;
      extraArgs = [
        "-w"
        "15"
        "-c"
        "10"
        "-d"
        "7"
        "-D"
        "${lib.getExe' pkgs.coreutils "timeout"} 5m ${lib.getExe' pkgs.systemctl-wait "systemctl-wait"} sleep --interval 10"
      ];
    };

    services.hypridle = {
      enable = true;
      settings = {
        general = {
          lock_cmd = "pidof hyprlock || hyprlock";
          before_sleep_cmd = "loginctl lock-session";
          after_sleep_cmd = "hyprctl dispatch 'hl.dsp.dpms({ action = \"enable\" })'";
          on_unlock_cmd = "${lib.getExe pkgs.session-time} --reset";
        };

        listener = [
          {
            timeout = 150;
            on-timeout = "brightnessctl -s set 10";
            on-resume = "brightnessctl -r";
          }
          {
            timeout = 30 * 60;
            on-timeout = "systemctl --user start hypridle-suspend.service";
            on-resume = "systemctl --user stop hypridle-suspend.service";
          }
        ];
      };
    };
    services.cliphist = {
      enable = true;
      systemdTargets = [ "graphical-session.target" ];
    };

    programs.swaybg = {
      enable = true;
      outputs."*" = {
        mode = "center";
        color = "#${backgroundColor}";
        image = "${wallpaperPng}";
      };
    };

    services.xdg-desktop-portal = {
      enable = true;
      target = "graphical-session.target";
      verbose = true;
      portals = with pkgs; [
        darkman
        xdg-desktop-portal-gtk
        gnome-keyring
      ];
    };

    services.xdg-desktop-portal-hyprland = {
      enable = true;
      target = "graphical-session.target";
      settings = {
        # Skip the interactive screencopy picker and pick the current monitor non-interactively.
        screencopy.custom_picker_binary =
          let
            screencopy-picker = pkgs.writeShellApplication {
              name = "screencopy-picker";
              runtimeInputs = [
                config.wayland.windowManager.hyprland.finalPackage
                pkgs.jq
              ];
              text = ''
                echo "[SELECTION]/screen:$(hyprctl activeworkspace -j | jq --raw-output .monitor)"
              '';
            };
          in
          "${screencopy-picker}/bin/screencopy-picker";
      };
    };

    dconf = {
      enable = true;
      settings = {
        "org/gnome/desktop/interface".icon-theme = "Papirus-Dark";
        "org/gnome/desktop/sound" = {
          event-sounds = false;
          input-feedback-sounds = false;
        };
      };
    };

    programs.chromium.enable = true;

    programs.lazygit = {
      enable = true;
      settings = {
        git.overrideGpg = true;
        # Periodic fetches trip the UniFi IPS (repeated SSH to github.com)
        git.autoFetch = false;
        customCommands = [
          {
            key = "N";
            context = "global";
            command = "git fetch upstream HEAD && git checkout FETCH_HEAD";
          }
          {
            key = "U";
            context = "global";
            command = "git pull upstream HEAD";
          }
          {
            key = "T";
            context = "global";
            command = "${lib.getExe pkgs.tuicr} -w";
            description = "Review working tree with tuicr";
            output = "terminal";
          }
        ];
        os.copyToClipboardCmd =
          let
            copyToClipboard = pkgs.writeShellScriptBin "copyToClipboard" ''
              if [[ "$TERM" =~ ^(screen|tmux) ]]; then
                printf "\033Ptmux;\033\033]52;c;$(printf "$@" | base64 -w 0)\a\033\\" > /dev/tty
              else
                printf "\033]52;c;$(printf "$@" | base64 -w 0)\a" > /dev/tty
              fi
            '';
          in
          ''
            ${copyToClipboard}/bin/copyToClipboard {{text}}
          '';
        os.readFromClipboardCmd = ''
          ${pkgs.wl-clipboard-rs}/bin/wl-paste
        '';
      };
    };

    fonts.fontconfig.enable = true;
    manual.manpages.enable = false;
    # Fish enables man cache generation by default, which triggers noisy mandb warnings.
    programs.man.generateCaches = false;
    gtk = {
      enable = true;
      font = {
        name = "Noto Sans 10";
        package = pkgs.noto-fonts;
      };
      iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.papirus-icon-theme;
      };
      theme = {
        name = "Adwaita-dark";
        package = pkgs.gnome-themes-extra;
      };
      gtk4.theme = config.gtk.theme;
      gtk2.extraConfig = ''
        gtk-error-bell = 0
      '';

      gtk3.extraConfig = {
        gtk-error-bell = 0;
      };
    };
    programs.ssh = {
      enable = true;
      # To prepare for default config deprecation.
      enableDefaultConfig = false;
      settings =
        let
          # The private key lives in Bitwarden, which serves it through its SSH agent.
          personalSshPublicKey = pkgs.writeText "personal.pub" ''
            ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDEW8nd/n9zXuw9gHYeISUWgz5ou2Bjogtm27b5AunXSeUtgfJSDMRvxx+BhjI0zVorXY6E2VNKvcLodPFq6vjGUY/s91ICojrOwgLirwLqiEno0tpa2t1XyApDvf8Ul2ItUOeGA/+4L4NgY0QGrCurKukzWCUsvVmWnWJTOEy2Za436BPjyOnZIjhpJ76JwhjsRoM5yQipGpErnr1zq31u+eX94IdN0DcJsVsAz9vpoydwBf1X2OLrKcDn6wzRBSsZDgUmJXpuekizzN0Qso0qPzICVkZSRtYax5ifFymGR8QqH+JsYtJjT5Wsr5QUxs/D8ULWs7OvbKH7VJTge/KIc/IJUGJxpWwAVY5bOaJub6z9pN2eb0ypAbVRITBWlzDXdUyP3aenREjFSemHCGdyMZh8xN1erZA4kMKOlN8qOizC0QPkw+dbKzMJUWSIhK/jYP5czPkZq3APN1EsFrIMv3FpsktPB4wuS+oK4oxzxViY3P9A/DxJhV7rc7rFLODAfRTHvLrfOHOPLrtylb8Xm8v1g5hLLEM5exZ/JL+s+NZkUA0a08dI+q1Wku1rxLhYyWHOamNSsHiq6GkJ45lviGoSYRsH7orO7VW3sBLuK+FjrI8zfrsTh7eeaaoFLV3c201HurZrhAWhQquKyIwuatIhG9ptHC3Pxkik7JMsJw== bob@personal-2026
          '';
        in
        {
          "github.com" = lib.hm.dag.entryBefore [ "*" ] {
            User = "git";
            # TODO: drop github_ed25519 once the Bitwarden key works everywhere.
            IdentityFile = [
              "${personalSshPublicKey}"
              "~/.ssh/github_ed25519"
            ];
            IdentityAgent = "~/.bitwarden-ssh-agent.sock";
            IdentitiesOnly = true;
            KexAlgorithms = "mlkem768x25519-sha256,sntrup761x25519-sha512";
          };
          "gist.github.com" = lib.hm.dag.entryBefore [ "*" ] {
            User = "git";
            IdentityFile = [
              "${personalSshPublicKey}"
              "~/.ssh/github_ed25519"
            ];
            IdentityAgent = "~/.bitwarden-ssh-agent.sock";
            IdentitiesOnly = true;
          };
          # Personal cluster: rpi1, rpi2 (over WireGuard) and forge.
          "rpi1 rpi2 192.168.1.6 10.100.0.1 10.100.0.2 192.168.1.17" = lib.hm.dag.entryBefore [ "*" ] {
            # TODO: drop id_ed25519 once the Bitwarden key works everywhere.
            IdentityFile = [
              "${personalSshPublicKey}"
              "~/.ssh/id_ed25519"
            ];
            IdentityAgent = "~/.bitwarden-ssh-agent.sock";
            IdentitiesOnly = true;
          };
          "*".ServerAliveInterval = 180;
        };
    };
    programs.fzf = {
      enable = true;
      # Atuin owns Ctrl-R for history search; yield fzf's Ctrl-R binding to it.
      # fzf keeps Ctrl-T (files) and Alt-C (directories).
      historyWidget.command = "";
    };
    programs.bat.enable = true;
    programs.fish = {
      enable = true;
      interactiveShellInit = ''
        set fish_greeting

        # Capture the Hyprland window address for notifications (only in Ghostty).
        # terminal gives new windows a unique class, so this also works when the
        # window opens in the background and never becomes the active window.
        if test "$TERM_PROGRAM" = ghostty
          if test -n "$HYPR_WINDOW_CLASS"
            for attempt in (seq 1 50)
              set window_address (hyprctl clients -j | ${pkgs.jq}/bin/jq -r --arg class "$HYPR_WINDOW_CLASS" \
                '.[] | select(.class == $class) | .address | ltrimstr("0x")')
              if test -n "$window_address"
                set -gx HYPR_WINDOW_ADDRESS "$window_address"
                break
              end
              sleep 0.1
            end
          else
            set -gx HYPR_WINDOW_ADDRESS (hyprctl activewindow -j | ${pkgs.jq}/bin/jq -r '.address | ltrimstr("0x")')
          end
        end
      '';
    };

    programs.starship = {
      enable = true;
      settings = {
        character = {
          success_symbol = "[\\$](bold blue)";
          error_symbol = "[\\$](bold red)";
        };
      };
    };

    programs.atuin = {
      enable = true;
      flags = [ "--disable-up-arrow" ];
      settings = {
        auto_sync = false;
        update_check = false;
        style = "compact";
        ui.columns = [
          "duration"
          "time"
          "directory"
          "command"
        ];
      };
    };

    programs.zoxide.enable = true;

    qt = {
      enable = true;
      platformTheme.name = "adwaita";
      style = {
        name = "adwaita";
        package = pkgs.adwaita-qt;
      };
    };

    services.gpg-agent.enable = true;

    services.statebus.enable = true;
    services.mpris-proxy.enable = true;
    # The upstream package bundles Tesseract language data (English, Polish,
    # and script detection) and configures TESSDATA_PREFIX for OCR.
    systemd.user.services.unisic = {
      Unit = {
        Description = "Unisic screenshot and recording service";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Service = {
        ExecStart = "${lib.getExe pkgs.unisic} --tray-only";
        Restart = "on-failure";
        Slice = "session.slice";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    services.darkman = {
      enable = true;
      settings = {
        lat = 51.974882858758626;
        lng = 5.9115896491034565;
      };
    };

    services.gammastep = {
      enable = true;
      latitude = 51.974882858758626;
      longitude = 5.9115896491034565;
      temperature.day = 5500;
      temperature.night = 3700;
      tray = true;
    };

    services.xsettingsd = {
      enable = true;
      settings = {
        "Net/ThemeName" = "Adwaita-dark";
        "Net/IconThemeName" = "Papirus-Dark";
        "Xft/Antialias" = true;
        "Xft/Hinting" = true;
        "Xft/RGBA" = "rgb";
      };
    };
    systemd.user.services.xsettingsd = {
      Unit = {
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Install.WantedBy = lib.mkForce [ "graphical-session.target" ];
    };

    programs.ghostty = {
      enable = true;
      settings = {
        window-decoration = false;
        resize-overlay = "never";
        theme = "dark:Adwaita Dark,light:Adwaita";
        keybind = [
          "shift+enter=text:\\n"
        ];
        app-notifications = [
          "no-clipboard-copy"
        ];

      };
    };

    xdg.enable = true;
    # news.display = "silent";

    home.pointerCursor = {
      enable = true;
      x11.enable = true;
      gtk.enable = true;
      hyprcursor.enable = true;
      name = "Vanilla-DMZ";
      package = pkgs.vanilla-dmz;
      size = 128;
    };

    home.shellAliases = {
      g = "git";
      bw = "bwbio";
    };

    programs.git = {
      enable = true;
      package = pkgs.gitFull;
      hooks.post-checkout = ./git-hooks/post-checkout;

      includes = [ { path = "${config.xdg.configHome}/git/local.inc"; } ];

      signing = {
        # TODO: create ~/.ssh/git_signing on nac44250 before switching there and
        # add it to GitHub as a signing key. Commits fail without it.
        key = "~/.ssh/git_signing.pub";
        signByDefault = true;
        format = "ssh";
      };

      ignores = [
        "vendor"
        "workspace.code-workspace"

        # Always ignore devenv.sh temporary files.
        ".devenv"
        ".devenv.flake.nix"
        ".nix/"
        ".pi-subagents"
        ".envrc.local"
      ];
      settings = {
        user = {
          name = "Bob van der Linden";
          email = "bobvanderlinden@gmail.com";
        };

        alias = {
          unstage = "reset HEAD --";
          sw = "switch";
          co = "checkout";
          c = "commit";
          b = "branch";
          p = "push";
          pf = "push --force-with-lease --force";
          d = "diff";
          a = "add";
          s = "status";
          f = "fetch";
          t = "tag";
          bl = "blame -w -C -C -C";
          l = "log --graph --pretty='%Cred%h%Creset - %C(bold blue)<%an>%Creset %s%C(yellow)%d%Creset %Cgreen(%cr)' --abbrev-commit --date=relative";
          fixup = ''!f() { commit=$(git rev-parse "$1") && git commit --fixup="$commit" && git rebase --autosquash --autostash "$commit~"; }; f'';
          pr-init = ''
            !git fetch upstream HEAD && git checkout upstream/HEAD -b $1
          '';
          pr-diff = "diff upstream/HEAD...HEAD";
          pr-log = "l upstream/HEAD..";
          pr-edit = "rebase --interactive --autosquash --rerere-autoupdate --rebase-merges --fork-point upstream/HEAD";
          pr-update = "pull --rebase=merges upstream HEAD";
          pr-bisect = "!git bisect start && git bisect bad HEAD; git bisect good $(git merge-base --fork-point upstream/HEAD HEAD)";
        };

        init.defaultBranch = "main";

        column.ui = "auto";

        core.editor = "code --wait";

        # Show diff in commit message editor.
        commit.verbose = true;

        # Use more descriptive diff prefixes than a/ and b/.
        # See https://git-scm.com/docs/diff-config#Documentation/diff-config.txt-diffmnemonicPrefix
        diff.mnemonicPrefix = true;

        diff.algorithm = "patience";

        # Show moved lines in diff.
        diff.colorMoved = "zebra";

        diff.renames = true;

        push.default = "current";
        push.autoSetupRemote = true;
        pull.rebase = true;

        rebase.autoSquash = true;
        rebase.autoStash = true;
        rebase.rebaseMerges = true;
        rebase.updateRefs = true;

        # Record and replay conflict resolutions.
        rerere.enabled = true;
        rerere.autoupdate = true;

        # Sort last committed branches to top.
        branch.sort = "-committerdate";

        # Sort highest version to top.
        tag.sort = "-v:refname";

        credential.helper = "${config.programs.git.package}/bin/git-credential-libsecret";

        # Avoid hint: use --reapply-cherry-picks to include skipped commits
        advice.skippedCherryPicks = false;

        # Avoid hint: use git switch -c <new-branch-name> to retain commits
        advice.detachedHead = false;

        help.autocorrect = "prompt";

        url."git@github.com:".insteadOf = [
          # Normalize GitHub URLs to SSH to avoid authentication issues with HTTPS.
          "https://github.com/"

          # Allows typing `git clone github:owner/repo`.
          "github:"
        ];

        # Source: https://github.com/rust-lang/cargo/issues/3381#issuecomment-1193730972
        # avoid issues where the cargo-edit tool tries to clone from a repo you do not have WRITE access to.
        # we already use SSH for every github repo, and so this puts the clone back to using HTTPS.
        url."https://github.com/rust-lang/crates.io-index".insteadOf =
          "https://github.com/rust-lang/crates.io-index";

        # avoid issues where the `cargo audit` command tries to clone from a repo you do not have WRITE access to.
        # we already use SSH for every github repo, and so this puts the clone back to using HTTPS.
        url."https://github.com/RustSec/advisory-db".insteadOf = "https://github.com/RustSec/advisory-db";

        # Let git absorb look at 100 parents.
        absorb.maxStack = 100;
      };
    };

    programs.difftastic = {
      enable = true;
      git.enable = true;
    };

    programs.mergiraf = {
      enable = true;
      enableJujutsuIntegration = true;
      enableGitIntegration = true;
    };
    programs.gh = {
      enable = true;
      extensions = [
        pkgs.gh-stack
      ];
      settings = {
        # See https://github.com/nix-community/home-manager/issues/4744
        version = "1";
        editor = "code --wait";
        aliases.wait-ci = "!exec ${pkgs.python3}/bin/python3 ${./gh-wait-ci.py} \"$@\"";
      };
    };
    programs.gh-dash.enable = true;
    programs.jq.enable = true;
    programs.neovim = {
      enable = true;
      withRuby = true;
      withPython3 = true;
    };
    programs.nix-index.enable = true;

    # Source: https://discourse.nixos.org/t/atril-is-blurry-engrampa-is-not-sway-scale-2/2865/2
    xresources.properties."Xft.dpi" = "96";

    programs.direnv = {
      enable = true;
      nix-direnv.enable = true;

      # Store .envrc files outside of project directories.
      # Source: https://github.com/nix-community/nix-direnv#storing-direnv-outside-the-project-directory
      stdlib = builtins.readFile ./direnvrc;
    };
    programs.htop.enable = true;

    services.activitywatch = {
      enable = false;
      watchers = {
        aw-watcher-window-hyprland = {
          package = pkgs.aw-watcher-window-hyprland;
        };
      };
    };

    home.stateVersion = "21.03";
  };
}
