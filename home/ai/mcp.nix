# Shared MCP server catalogue and per-agent renderers.
#
# Each agent's module calls the adapter for its config format, so adding or
# removing an MCP server is a single edit in the `servers` attrset.
{
  lib,
  pkgs,
  rbwSecret,
}:
let
  inherit (lib)
    concatMapStringsSep
    concatStringsSep
    mapAttrs
    mapAttrsToList
    optionalString
    ;

  # Canonical server definitions. A `url` is a remote HTTP server; a `command`
  # is a local stdio server.
  #
  # `auth` describes a header carrying a secret: `env` is the environment
  # variable agents read, `secret` is the Bitwarden field, `header` defaults to
  # Authorization and `scheme` is prefixed to the value.
  #
  # `agents` restricts a server to the listed agents; omit it for every agent.
  servers = {
    context7 = {
      url = "https://mcp.context7.com/mcp";
      description = "Context7 documentation search";
      auth = {
        env = "CONTEXT7_API_KEY";
        secret = "CONTEXT7_API_KEY";
        header = "CONTEXT7_API_KEY";
        scheme = "";
      };
      agents = [ "opencode" ];
    };
    linear = {
      url = "https://mcp.linear.app/mcp";
      description = "Linear issues, projects, and documents";
      auth = {
        env = "LINEAR_API_KEY";
        secret = "LINEAR_API_KEY";
        helper = true;
        oauth = false;
      };
      # agy sends ${VAR} headers literally (google-antigravity/antigravity-cli#233),
      # and codex is often launched outside the fish wrapper.
      agents = [
        "autolith"
        "claude-code"
        "maki"
        "opencode"
        "pi"
      ];
    };
    baratorama-admin = {
      url = "https://baratorama-vps.ribbon-gila.ts.net/admin/mcp";
      description = "Baratorama admin MCP: inbox, catalog search, failure groups, review clusters, operations";
      auth = {
        env = "ADMIN_MCP_TOKEN";
        secret = "ADMIN_MCP_TOKEN";
        oauth = false;
      };
      agents = [
        "autolith"
        "claude-code"
        "maki"
        "opencode"
        "pi"
      ];
    };
    paper = {
      command = "/home/osdva/.paper/bin/paper";
      args = [ "mcp" ];
      description = "Paper design files";
    };
    blender = {
      command = lib.getExe pkgs.blender-mcp;
      description = "Blender: scene building and scripting in a live Blender session";
    };
  };

  forAgent = agent: lib.filterAttrs (_: s: !(s ? agents) || builtins.elem agent s.agents) servers;

  authServers = agent: lib.filterAttrs (_: s: s ? auth) (forAgent agent);

  # Environment variable -> Bitwarden field for servers an agent authenticates to.
  authEnv =
    agent: lib.mapAttrs' (_: s: lib.nameValuePair s.auth.env s.auth.secret) (authServers agent);

  # Fish command-prefix assignments: LINEAR_API_KEY=(rbw ... 2>/dev/null) ...
  fishEnvPrefix =
    agent:
    concatStringsSep " " (
      mapAttrsToList (env: secret: "${env}=(${rbwSecret secret} 2>/dev/null)") (authEnv agent)
    );

  # Literal ${VAR} for configs that expand it at runtime (maki, pi and Claude).
  envRef = env: "\${" + env + "}";

  headerName = s: s.auth.header or "Authorization";
  headerValue = s: "${s.auth.scheme or "Bearer "}${envRef s.auth.env}";

  autolithEnvName =
    name: "AUTOLITH_MCP_${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] name)}_AUTHORIZATION";

  autolithAuthEnv =
    agent:
    lib.mapAttrs' (name: s: lib.nameValuePair (autolithEnvName name) s.auth.secret) (authServers agent);

  toMaki =
    agent:
    let
      render =
        name: s:
        if s ? url then
          ''
            # ${s.description}
            [mcp.${name}]
            url = "${s.url}"
            ${optionalString (s ? auth) ''headers = { ${headerName s} = "${headerValue s}" }''}
          ''
        else
          ''
            # ${s.description}
            [mcp.${name}]
            command = [ ${concatMapStringsSep ", " (c: "\"${c}\"") ([ s.command ] ++ (s.args or [ ]))} ]
          '';
    in
    concatStringsSep "\n" (mapAttrsToList render (forAgent agent));

  toAutolith =
    agent:
    let
      render =
        name: s:
        if s ? url then
          ''
            (:name "${name}"
             :transport
             (:type :http
              :url "${s.url}"
              ${
                optionalString (s ? auth) '':headers (("${headerName s}" :environment "${autolithEnvName name}"))''
              })
             :required-p nil)
          ''
        else
          ''
            (:name "${name}"
             :transport
             (:type :stdio
              :command "${s.command}"
              ${optionalString ((s.args or [ ]) != [ ])
                ":arguments (${concatMapStringsSep " " (a: "\"${a}\"") s.args})"
              }
              :environment (("HOME" :environment "HOME")))
             :required-p nil)
          '';
    in
    ''
      (:version 1
       :servers
       (${concatStringsSep "\n" (mapAttrsToList render (forAgent agent))}))
    '';

  toAgy =
    agent:
    mapAttrs (
      _: s:
      if s ? url then
        { serverUrl = s.url; } // lib.optionalAttrs (s ? auth) { headers.${headerName s} = headerValue s; }
      else
        { inherit (s) command; } // lib.optionalAttrs ((s.args or [ ]) != [ ]) { inherit (s) args; }
    ) (forAgent agent);

  toPi =
    agent:
    mapAttrs (
      _: s:
      let
        description = lib.optionalAttrs (s ? description) { inherit (s) description; };
      in
      if s ? url then
        {
          inherit (s) url;
        }
        // (
          if s ? auth then
            if s.auth.helper or false then
              {
                headers.${headerName s} = "!echo ${s.auth.scheme or "Bearer "}$(${rbwSecret s.auth.secret})";
              }
            else
              { headers.${headerName s} = headerValue s; }
          else
            { }
        )
        // description
      else
        {
          type = "stdio";
          inherit (s) command;
        }
        // lib.optionalAttrs ((s.args or [ ]) != [ ]) { inherit (s) args; }
        // description
    ) (forAgent agent);

  toClaude =
    agent:
    mapAttrs (
      _: s:
      if s ? url then
        {
          type = "http";
          inherit (s) url;
        }
        // (
          if s ? auth then
            if s.auth.helper or false then
              {
                headersHelper = "printf '{\"Authorization\": \"Bearer %s\"}' \"$(${rbwSecret s.auth.secret} 2>/dev/null)\"";
              }
            else
              { headers.${headerName s} = headerValue s; }
          else
            { }
        )
      else
        {
          type = "stdio";
          inherit (s) command;
        }
        // lib.optionalAttrs ((s.args or [ ]) != [ ]) { inherit (s) args; }
    ) (forAgent agent);

  toOpencode =
    agent:
    mapAttrs (
      _: s:
      if s ? url then
        {
          type = "remote";
          inherit (s) url;
        }
        // lib.optionalAttrs (s ? auth) (
          {
            headers.${headerName s} = "${s.auth.scheme or "Bearer "}{env:${s.auth.env}}";
          }
          // lib.optionalAttrs (s.auth ? oauth) { inherit (s.auth) oauth; }
        )
      else
        {
          type = "local";
          command = [ s.command ] ++ (s.args or [ ]);
        }
    ) (forAgent agent);

  toCodex =
    agent:
    mapAttrs (
      _: s:
      if s ? url then
        { inherit (s) url; } // lib.optionalAttrs (s ? auth) { bearer_token_env_var = s.auth.env; }
      else
        { inherit (s) command; } // lib.optionalAttrs ((s.args or [ ]) != [ ]) { inherit (s) args; }
    ) (forAgent agent);
in
{
  inherit
    servers
    forAgent
    authEnv
    fishEnvPrefix
    autolithAuthEnv
    toMaki
    toAutolith
    toAgy
    toPi
    toClaude
    toOpencode
    toCodex
    ;
}
