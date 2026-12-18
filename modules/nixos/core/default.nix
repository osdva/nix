# Everything every host gets: laptops, desktops and homelab servers.
{
  config,
  lib,
  pkgs,
  inputs,
  user,
  hostname,
  flakeDir,
  ...
}:
{
  networking.hostName = hostname;

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [
        "root"
        "@wheel"
      ];
      # Numtide's cache serves the source-built llm-agents.nix packages
      # (codex, rtk, ...). Hits require llm-agents to build against its own
      # nixpkgs pin (see flake.nix).
      extra-substituters = [ "https://cache.numtide.com" ];
      extra-trusted-public-keys = [
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
      # Emergency GC: if free space drops below 5 GiB during a build, Nix
      # collects garbage until 20 GiB are free (only unreferenced paths).
      min-free = 5 * 1024 * 1024 * 1024;
      max-free = 20 * 1024 * 1024 * 1024;
    };
    # Dedupe identical files weekly instead of on every build
    # (auto-optimise-store slows down each build).
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };
    # Generations are pruned by `nh clean` below, not nix.gc.
    # `nix run nixpkgs#foo` and <nixpkgs> use the same nixpkgs as the system.
    registry.nixpkgs.flake = inputs.nixpkgs;
    nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];
    channel.enable = false;
  };
  nixpkgs.config.allowUnfree = true;

  # AppImage runtime requirement, owned here so it doesn't ride
  # implicitly on GVFS: fuse2 + fuse3, setuid fusermount wrappers in
  # /run/wrappers/bin. Gear Lever and raw AppImages both need fusermount2.
  programs.fuse.enable = true;

  # Run AppImages transparently: binfmt maps the `\x7fELF....AI\x0[12]` magic
  # to appimage-run, which mounts via the FHS env (no libfuse dlopen issue).
  # Needed for direct execution (Gear Lever entries, ./foo.AppImage); GVFS
  # enables fuse for us, but don't rely on it.
  programs.appimage.enable = true;
  programs.appimage.binfmt = true;

  # nh: `nh os switch` / `nh os boot` / `nh os build` with a diff of what changes,
  # `nh search`, and periodic cleanup that always keeps recent generations.
  #
  # Weekly, for system + Home Manager + user profiles: keep the newest 5
  # generations and anything from the last 7 days, delete the rest, then GC.
  # --no-gcroots leaves `result` links and direnv/nix-direnv shells alone, so
  # project devShells don't get re-downloaded after every cleanup.
  programs.nh = {
    enable = true;
    flake = flakeDir;
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = "--keep 5 --keep-since 7d --no-gcroots";
    };
  };

  # Boot: systemd-boot on UEFI by default; hosts override when needed.
  # Boot menu shows the last 10 generations; this also caps kernels/initrds
  # on the 1 GiB ESP (older generations stay rollback-able via
  # `nixos-rebuild switch --rollback` until nh clean removes them).
  boot.loader.systemd-boot = {
    enable = lib.mkDefault true;
    configurationLimit = lib.mkDefault 10;
  };
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
  boot.tmp.cleanOnBoot = true;
  # Between boots, the daily systemd-tmpfiles-clean drops /tmp entries not
  # modified in 10 days. systemd's own tmp.conf rule also counts access and
  # change times, so anything merely read (du, find, indexers) never aged out.
  # 10-tmp-age.conf sorts before tmp.conf, so this line wins over it.
  systemd.tmpfiles.settings."10-tmp-age"."/tmp".q = {
    mode = "1777";
    user = "root";
    group = "root";
    age = "m:10d";
  };

  # Locale: English UI, Brazilian formats and keyboard. Hosts can override.
  time.timeZone = lib.mkDefault "America/Sao_Paulo";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = lib.genAttrs [
    "LC_ADDRESS"
    "LC_IDENTIFICATION"
    "LC_MEASUREMENT"
    "LC_MONETARY"
    "LC_NAME"
    "LC_NUMERIC"
    "LC_PAPER"
    "LC_TELEPHONE"
    "LC_TIME"
  ] (_: "pt_BR.UTF-8");
  console.keyMap = lib.mkDefault "br-abnt2";
  services.xserver.xkb = {
    layout = lib.mkDefault "br";
    variant = lib.mkDefault "thinkpad";
  };

  networking.networkmanager.enable = lib.mkDefault true;
  networking.firewall.enable = true;

  # Tailnet client: reaches the homelab and the Baratorama VPS (SSH there is
  # tailnet-only). Join once per machine with `tailscale up`. The tailnet
  # interface stays firewalled like any other; only UDP 41641 opens, for
  # direct peer connections.
  #
  # --operator hands the daemon's LocalAPI socket to the user, which is what
  # lets `tailscale up`/`status` run without sudo and what the Trayscale GUI
  # in home/desktop/tailscale.nix needs to talk to tailscaled at all.
  services.tailscale = {
    enable = true;
    openFirewall = true;
    extraSetFlags = [ "--operator=${user}" ];
  };

  # Key-only SSH with the keys in keys/osdva.pub (hosts can add more). The port
  # stays closed unless a role opens it (server.nix), so laptops on public
  # networks don't expose sshd.
  services.openssh = {
    enable = true;
    openFirewall = lib.mkDefault false;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  services.fstrim.enable = true;
  services.fwupd.enable = true;
  hardware.enableRedistributableFirmware = true;

  security.sudo.wheelNeedsPassword = lib.mkDefault true;

  programs.fish.enable = true;
  # Users and groups are fully declarative; passwords live in hashedPasswordFile
  # or are set once with `passwd` (mutableUsers keeps that working).
  users.users.${user} = {
    isNormalUser = true;
    description = "Arthur Diniz";
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keyFiles = [ ../../../keys/osdva.pub ];
  };

  environment.systemPackages = with pkgs; [
    git
    curl
    wget
    vim
    usbutils
    pciutils
    lm_sensors
  ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "hm-backup";
    extraSpecialArgs = {
      inherit
        inputs
        user
        hostname
        flakeDir
        ;
    };
    users.${user} = {
      imports = [ ../../../home ];
      # Like system.stateVersion: the release this host was first installed with.
      home.stateVersion = lib.mkDefault config.system.stateVersion;
    };
  };
}
