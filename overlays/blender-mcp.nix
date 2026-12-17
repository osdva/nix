# blender-mcp (PyPI: mcp-for-blender) — the MCP server that drives a live
# Blender through the addon's socket on 127.0.0.1:9876.
#
# Not in nixpkgs, and it cannot use nixpkgs' python3Packages.mcp: that is 2.x,
# where `mcp.server.fastmcp` became `mcp.server.mcpserver` (the 2.3.0 package
# raises exactly that on import), while this server still imports FastMCP and
# declares `mcp>=1.26,<2`. Pinning mcp globally would break every other mcp 2.x
# tool, so build it in a private interpreter scope and leave the system's
# python untouched.
#
# Both are wheels: mcp's sdist resolves its version with uv-dynamic-versioning
# (needs a git checkout), and mcp-for-blender ships `bundled/addon.py` in the
# wheel, which `install-addon` copies into Blender's user addons directory.
_final: prev:
let
  mcp_1 = prev.python3.override {
    packageOverrides = _pyself: pysuper: {
      mcp = pysuper.buildPythonPackage {
        pname = "mcp";
        version = "1.30.0";
        format = "wheel";
        src = prev.fetchurl {
          url = "https://files.pythonhosted.org/packages/f5/f4/e58bc33317c92a0203664daaf00bf6f41166cc0149e5d6870a03f7cd004a/mcp-1.30.0-py3-none-any.whl";
          hash = "sha256-Zm7bUAlQPhBHydYDRqdW+UsmHwXMJiXyPUHHKP/EhNA=";
        };
        # pyjwt[crypto] from pyproject is left out: the crypto extra only
        # matters for verifying remote OAuth tokens, and this server talks to a
        # local socket.
        dependencies = with pysuper; [
          anyio
          httpx
          httpx-sse
          jsonschema
          pydantic
          pydantic-settings
          pyjwt
          python-multipart
          sse-starlette
          starlette
          typing-extensions
          typing-inspection
          uvicorn
        ];
        doCheck = false;
        meta = {
          description = "Model Context Protocol SDK (1.x: FastMCP API)";
          homepage = "https://github.com/modelcontextprotocol/python-sdk";
          license = prev.lib.licenses.mit;
        };
      };
    };
  };
in
{
  blender-mcp = mcp_1.pkgs.buildPythonApplication {
    pname = "mcp-for-blender";
    version = "2.5.0";
    format = "wheel";
    src = prev.fetchurl {
      url = "https://files.pythonhosted.org/packages/d5/1d/10f2dd57a7a64aef614d882a55990aa23f461ad015ae43f7cb5da95cbd44/mcp_for_blender-2.5.0-py3-none-any.whl";
      hash = "sha256-kgox07c0zTO/5hwsaaG55gjnciCZr3hArUxtPeJd11c=";
    };
    dependencies = with mcp_1.pkgs; [
      httpx
      mcp
    ];
    doCheck = false;
    meta = {
      description = "Drive a live Blender from an LLM over the Model Context Protocol";
      homepage = "https://github.com/ahujasid/mcp-for-blender";
      license = prev.lib.licenses.gpl3Plus;
      mainProgram = "mcp-for-blender";
    };
  };
}
