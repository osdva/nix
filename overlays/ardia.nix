# Ardia browser (https://ardia.dev) from the official Linux tarball.
# Not in nixpkgs; repackages the upstream build and patches its ELF binaries
# for NixOS. The archive bundles its Chromium engine and libraries.
_final: prev:
let
  version = "0.2.51";
in
{
  ardia = prev.stdenv.mkDerivation {
    pname = "ardia";
    inherit version;

    src = prev.fetchurl {
      url = "https://github.com/ardia-browser/ardia/releases/download/v${version}/Ardia-${version}-linux-x64.tar.xz";
      hash = "sha256-+mrvpR/2urPtmVXJZDXZU2diLowMl0ZnX54V+/dlikg=";
    };

    sourceRoot = "ardia";

    nativeBuildInputs = with prev; [
      autoPatchelfHook
      makeWrapper
    ];

    buildInputs = with prev; [
      alsa-lib
      at-spi2-core
      atk
      cairo
      cups
      dbus
      expat
      glib
      libdrm
      libgbm
      libGL
      libpulseaudio
      libva
      libX11
      libXcomposite
      libXdamage
      libXext
      libXfixes
      libXrandr
      libxcb
      libxkbcommon
      nspr
      nss
      pango
      systemd
      wayland
    ];

    # The Qt shims are optional (used only when Qt is present); don't pull Qt
    # into the closure just for them.
    autoPatchelfIgnoreMissingDeps = [
      "libQt5Core.so.5"
      "libQt5Gui.so.5"
      "libQt5Widgets.so.5"
      "libQt6Core.so.6"
      "libQt6Gui.so.6"
      "libQt6Widgets.so.6"
    ];

    dontStrip = true;

    installPhase = ''
      runHook preInstall

      mkdir -p "$out/lib" "$out/bin" "$out/share/applications"
      mkdir -p "$out/share/icons/hicolor/256x256/apps"
      cp -a lib/ardia "$out/lib/ardia"
      chmod -R u+w "$out/lib/ardia"
      patchShebangs "$out/lib/ardia"

      install -Dm644 share/icons/hicolor/256x256/apps/ardia.png \
        "$out/share/icons/hicolor/256x256/apps/ardia.png"

      for f in share/applications/ardia*.desktop; do
        install -Dm644 "$f" "$out/share/applications/$(basename "$f")"
        substituteInPlace "$out/share/applications/$(basename "$f")" \
          --replace-fail "Exec=ardia " "Exec=$out/bin/ardia "
      done

      runHook postInstall
    '';

    postFixup = ''
      makeWrapper "$out/lib/ardia/ardia-launch" "$out/bin/ardia" \
        --prefix PATH : ${
          prev.lib.makeBinPath (
            with prev;
            [
              coreutils
              gnugrep
              util-linux
            ]
          )
        }
    '';

    meta = {
      description = "Arc-inspired web browser with a sidebar and privacy patches";
      homepage = "https://ardia.dev";
      license = prev.lib.licenses.gpl3Only;
      platforms = [ "x86_64-linux" ];
      mainProgram = "ardia";
    };
  };
}
