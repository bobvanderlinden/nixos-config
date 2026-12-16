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

  openAiHost = "eu.api.openai.com";
  piModels = {
    providers = {
      openai = {
        baseUrl = "https://${openAiHost}/v1";
        apiKey = "!${pkgs.libsecret}/bin/secret-tool lookup application pi host ${openAiHost} service openai";
        models = [
          {
            id = "gpt-6.3-astra";
            name = "GPT-6.3 Astra";
            api = "openai-responses";
            reasoning = true;
            input = [
              "text"
              "image"
            ];
            thinkingLevelMap = {
              off = null;
              minimal = null;
              xhigh = "xhigh";
              max = "max";
            };
            contextWindow = 272000;
            maxTokens = 128000;
            cost = {
              input = 8;
              output = 40;
              cacheRead = 0.4;
              cacheWrite = 10;
              tiers = [
                {
                  inputTokensAbove = 272000;
                  input = 16;
                  output = 60;
                  cacheRead = 0.8;
                  cacheWrite = 20;
                }
              ];
            };
            compat = {
              supportsStrictMode = true;
              supportsOpenAIGrammarTools = true;
              supportsAdditionalTools = true;
              supportsToolSearch = true;
              supportsMidConvoSystemMessages = true;
              supportsExplicitPromptCacheMode = true;
              supportsMidConvoEffort = true;
            };
          }
        ];
      };
      basalt = {
        baseUrl = "http://127.0.0.1:8080/v1";
        api = "openai-completions";
        apiKey = "basalt";
        compat = {
          supportsDeveloperRole = false;
          supportsReasoningEffort = true;
          supportsUsageInStreaming = true;
          maxTokensField = "max_tokens";
        };
        models = [
          {
            id = "qwen4-35b-a3b";
            name = "Qwen4-35B-A3B NVFP4 via Basalt";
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

  # pi-web-access writes curator and provider choices to web-search.json, so the
  # file stays writable and only this key is enforced. source_check overlaps with
  # web_search plus fetch_content and adds about 580 tokens to every request.
  home.activation.piWebAccessSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    settingsFile="${piConfigDir}/web-search.json"
    if [ ! -e "$settingsFile" ]; then
      run ${pkgs.coreutils}/bin/mkdir --parents "$(${pkgs.coreutils}/bin/dirname "$settingsFile")"
      run ${pkgs.bash}/bin/bash -c 'echo "{}" > "$1"' -- "$settingsFile"
    fi
    run ${pkgs.bash}/bin/bash -c '
      ${pkgs.jq}/bin/jq ".tools.sourceCheck.enabled = false" "$1" > "$1.next" && ${pkgs.coreutils}/bin/mv "$1.next" "$1"
    ' -- "$settingsFile"
  '';

  imports = [
    ./lsp.nix
    ./mcp.nix
    ./subagent.nix
    ./web.nix
  ];

  programs.nono.pi.enable = true;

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
      defaultProvider = "openai";
      defaultModel = "gpt-6.3-astra";
      defaultThinkingLevel = "medium";
      defaultTools = [ "+codemode" ];
      # The system prompt and tool schemas alone take 8-13k tokens. Keep
      # recent messages short enough to leave room after compaction.
      compaction.modelOverrides."basalt/qwen4-35b-a3b" = {
        reserveTokens = 8192;
        keepRecentTokens = 4096;
      };
      # The local mcp extension replaces the built-in MCP integration.
      extensions = [ "-builtin:mcp" ];
      npmCommand = [ "${pkgs.nodejs}/bin/npm" ];
      packages = [
        "npm:@earendil-works/pi-coding-agent@1.4.0"
        "npm:pi-web-access@0.37.0"
        "npm:@ayulab/pi-rewind"
        "npm:@ygncode/pi-web@0.0.1-beta.38"
        # Adds /supi-context. Its context_report agent tool stays unregistered
        # unless supi config sets context.agentToolEnabled.
        "npm:@mrclrchtr/supi-context@14.1.0"
      ];
    };

    context = impurity.link ./AGENTS.md;

  };
}
