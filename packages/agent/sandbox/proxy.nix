{ lib, services }:

let
  endpoints = lib.mapAttrsToList (
    name: service:
    let
      host = lib.toLower service.host;
      port = service.port or 443;
    in
    assert lib.assertMsg (builtins.match "[A-Za-z0-9][A-Za-z0-9.-]*|[0-9A-Fa-f:]+" host != null) (
      "agent: ${name} requires an exact HTTPS hostname or IP address"
    );
    assert lib.assertMsg (builtins.isInt port && port >= 1 && port <= 65535) (
      "agent: ${name} has an invalid HTTPS port"
    );
    {
      inherit name host port;
    }
  ) services;
  httpsRule = endpoint: {
    inherit (endpoint) host port;
    scheme = "https";
  };
  configured = map (
    endpoint:
    let
      inherit (endpoint) name;
      service = services.${name};
    in
    assert lib.assertMsg (!(service ? operations)) (
      "agent: ${name} still sets operations; remove them only after checking the upstream credential's scope"
    );
    {
      headers = service.requestHeaders or [ ];
      credentials = map (
        credential:
        let
          usesKeyring = credential ? lookup;
        in
        assert lib.assertMsg (usesKeyring != (credential ? source)) (
          "agent: ${name} credentials must define exactly one of lookup or source"
        );
        assert lib.assertMsg (
          if usesKeyring then credential.lookup != { } else credential.source.type == "exec"
        ) ("agent: ${name} requires a nonempty keyring lookup or an exec source");
        assert lib.assertMsg (!usesKeyring || (credential.lookup.host or endpoint.host) == endpoint.host) (
          "agent: ${name} derives the keyring host from its HTTPS host"
        );
        {
          keyring =
            if usesKeyring then
              {
                inherit name;
                lookup = credential.lookup // {
                  inherit (endpoint) host;
                };
                encoding = credential.encoding or null;
              }
            else
              null;
          secret = {
            source = if usesKeyring then { type = "file"; } else credential.source;
            inject = {
              inherit (credential) header;
              formatter = credential.formatter or "{{ .Value }}";
              require = true;
            };
            rules = [ ((httpsRule endpoint) // { require_tls = true; }) ];
          };
        }
      ) (service.credentials or [ ]);
    }
  ) endpoints;
  credentials = lib.concatMap (service: service.credentials) configured;
in
{
  inherit endpoints;
  keyring = lib.filter (item: item != null) (map (credential: credential.keyring) credentials);
  policy = {
    dns.enabled = false;
    proxy = {
      http_listen = "127.0.0.1:0";
      https_listen = "127.0.0.1:0";
    };
    tls.mode = "mitm";
    metrics.listen = "127.0.0.1:0";
    transforms = [
      {
        name = "allowlist";
        config = {
          warn = false;
          rules =
            map (endpoint: {
              inherit (endpoint) host port;
              methods = [ "CONNECT" ];
            }) endpoints
            ++ map httpsRule endpoints;
        };
      }
      {
        name = "header_allowlist";
        config.headers = lib.unique (
          [
            "Accept"
            "Accept-Encoding"
            "Content-Encoding"
            "Content-Length"
            "Content-Type"
            "Git-Protocol"
            "User-Agent"
            "X-GitHub-Api-Version"
            "OpenAI-Beta"
            "X-Client-Request-Id"
          ]
          ++ lib.concatMap (service: service.headers) configured
        );
      }
      {
        name = "secrets";
        config.secrets = map (credential: credential.secret) credentials;
      }
    ];
  };
}
