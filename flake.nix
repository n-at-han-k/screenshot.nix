{
  description = "Run an application under Xvfb and take a screenshot";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems =
        f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      mkScreenshot =
        pkgs:
        pkgs.writeShellApplication {
          name = "screenshot";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.util-linux
            pkgs.xorg-server
            pkgs.imagemagick
            pkgs.xdotool
          ];
          text = builtins.readFile ./screenshot.sh;
        };
    in
    {
      packages = forAllSystems (pkgs: {
        screenshot = mkScreenshot pkgs;
        default = mkScreenshot pkgs;
      });
      apps = forAllSystems (pkgs: {
        screenshot = {
          type = "app";
          program = "${mkScreenshot pkgs}/bin/screenshot";
        };
        default = {
          type = "app";
          program = "${mkScreenshot pkgs}/bin/screenshot";
        };
      });
    };
}
