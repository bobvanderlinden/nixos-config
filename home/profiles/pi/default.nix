{
  config,
  impurity,
  lib,
  pkgs,
  ...
}:
let
  piConfigDir = config.programs.pi-coding-agent.configDir;
  skillFiles = lib.filterAttrs (
    name: type: (type == "regular" && lib.hasSuffix ".md" name) || type == "directory"
  ) (builtins.readDir ./skills);
  skillFileLinks = lib.mapAttrs' (
    name: _:
    lib.nameValuePair "${piConfigDir}/skills/${name}" {
      source = impurity.link (./skills + "/${name}");
    }
  ) skillFiles;

  piModels = {
    providers = {
      strata = {
        baseUrl = "http://127.0.0.1:8080/v1";
        api = "openai-completions";
        apiKey = "strata";
        compat = {
          supportsDeveloperRole = false;
          supportsReasoningEffort = true;
          supportsUsageInStreaming = false;
          maxTokensField = "max_tokens";
        };
        models = [
          {
            id = "qwen3.8-flash-next";
            name = "Qwen3.8-Flash-Next IQ2_XS via Strata";
            reasoning = true;
            input = [ "text" ];
            contextWindow = 32768;
            maxTokens = 4096;
            cost = {
              input = 0;
              output = 0;
              cacheRead = 0;
              cacheWrite = 0;
            };
          }
        ];
      };

    };
  };
in
{
  home.file = skillFileLinks // {
    "${piConfigDir}/extensions" = {
      source = impurity.link ./extensions;
    };
    "${piConfigDir}/models.json" = {
      force = true;
      text = builtins.toJSON piModels;
    };
  };

  imports = [
    ./lsp.nix
    ./mcp.nix
    ./subagent.nix
    ./web.nix
  ];

  programs.nono.pi.enable = false;

  programs.pi-coding-agent = {
    enable = true;
    package = pkgs.pi;
    enableMcpIntegration = lib.mkDefault true;
    lsp.settings = {
      languages = {
        typescript = {
          command = "tsc";
          args = [
            "--lsp"
            "--stdio"
          ];
        };
        kotlin.command = "${pkgs.kmp-lsp}/bin/kmp-lsp";
      };
      extensions = {
        ".ts" = "typescript";
        ".tsx" = "typescript";
        ".mts" = "typescript";
        ".cts" = "typescript";
        ".kt" = "kotlin";
      };
    };

    mcp = {
      enable = false;
      mcpServers = {
        slite = {
          url = "https://api.slite.com/mcp";
          lifecycle = "lazy";
          auth = "oauth";
        };
      };
    };
    extraPackages = [
      pkgs.python3
      pkgs.nodejs
      pkgs.git
      pkgs.ripgrep
      pkgs.direnv
      pkgs.systemd
      pkgs.hyprland
      pkgs.coin
      pkgs.hypr-notify
    ];

    settings = {
      lastChangelogVersion = "1.1.0";
      collapseChangelog = true;
      enableAnalytics = false;
      enableInstallTelemetry = false;
      quietStartup = true;
      tuiMode = "regular";
      outputPad = 0;
      defaultProvider = "openai-codex";
      defaultModel = "gpt-6.1-sol";
      defaultThinkingLevel = "medium";
      defaultTools = [ "+codemode" ];
      npmCommand = [ "${pkgs.nodejs}/bin/npm" ];
      packages = [
        "npm:@earendil-works/pi-coding-agent@1.4.0"
        "npm:pi-web-access@0.37.0"
        "npm:@ayulab/pi-rewind"
        "npm:@ygncode/pi-web@0.0.1-beta.38"
      ];
    };

    context = impurity.link ./AGENTS.md;

  };
}
