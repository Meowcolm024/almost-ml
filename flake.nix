{
  description = "Almost ML";

  inputs = {
    # nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
    nixpkgs.url = "https://flakehub.com/f/DeterminateSystems/nixpkgs-weekly/*";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        hPkgs = pkgs.haskellPackages;
        project = pkgs.haskell.lib.overrideCabal (hPkgs.callCabal2nix "almost-ml" ./. { }) (old: {
          libraryToolDepends = (old.libraryToolDepends or [ ]) ++ [
            pkgs.makeWrapper
            pkgs.stdenv.cc
          ];
          postInstall = (old.postInstall or "") + ''
            wrapProgram "$out/bin/alml" --prefix PATH : ${pkgs.lib.makeBinPath [ pkgs.stdenv.cc ]}
          '';
        });
      in
      {
        packages.default = project;
        packages.project = project;
        checks.compiler = project;

        apps.default = {
          type = "app";
          program = pkgs.lib.getExe' project "alml";
        };

        devShells.default = hPkgs.shellFor {
          packages = _: [ project ];

          nativeBuildInputs = [
            pkgs.stdenv.cc
            pkgs.cabal-install
            pkgs.hpack
            hPkgs.haskell-language-server
            hPkgs.cabal-gild
            hPkgs.ormolu

            # Native benchmark runner and comparison compilers
            pkgs.python3
            pkgs.ocaml
            pkgs.lean4
            pkgs.mlton
            pkgs.swift
          ];

          buildInputs = [ ];

          shellHook = ''
            hpack --silent
          '';
        };
      }
    )
    // {
      templates.default = {
        path = ./.;
        description = "Almost ML compiler";
      };
    };
}
