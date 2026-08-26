{
  description = "Xinux support portal";

  inputs = {
    dream2nix.url = "github:lambdajon/dream2nix";
    # dream2nix.url = "path:/Users/lambdajon/expriements/dream2nix";
    nixpkgs.url = "github:nixos/nixpkgs/nixos-25.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs =
    {
      self,
      dream2nix,
      nixpkgs,
      nixpkgs-unstable,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
      eachSystem = nixpkgs.lib.genAttrs systems;
      pkgsUnstable = eachSystem (system: nixpkgs-unstable.legacyPackages."${system}");
    in
    {
      packages = eachSystem (system: {
        default = dream2nix.lib.evalModules {
          packageSets.nixpkgs = nixpkgs.legacyPackages.${system};
          modules = [
            ./default.nix
            {
              paths.projectRoot = ./.;
              paths.projectRootFile = "Sygnal.cabal";
              paths.package = ./.;
            }
          ];
        };
      });

      devShells = eachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          hlib = pkgs.haskell.lib;
          hp = pkgs.haskell.packages."ghc912".override {
            overrides = self: super: {
              brick = hlib.dontCheck (hlib.doJailbreak super.brick);
            };
          };
        in
        {
          default = pkgs.mkShell {
            nativeBuildInputs = [
              pkgs.cabal-install

              # hpkgs.cabal-install
              hp.haskell-language-server
              pkgsUnstable.${pkgs.system}.haskell.packages."ghc912".fourmolu
              hp.hlint
              hp.implicit-hie
              hp.ghcid
              hp.ghc
              hp.cabal-add
              hp.hpack
              hp.bindings-libzip
              hp.bzlib
              hp.bzlib-conduit
              hp.bzip2-clib
              hp.postgresql-libpq
              hp.postgresql-libpq-configure
              # hp.cabal-hoogle
              pkgsUnstable.${pkgs.system}.haskell.packages."ghc912".cabal-hoogle

              pkgs.haskellPackages.cabal-fmt
              pkgs.pkg-config
              pkgs.zlib
              pkgs.zlib.dev
              pkgs.bzip2
              pkgs.bzip2.dev
              pkgs.libzip
              pkgs.gnupg
              pkgs.libpq
              pkgs.libpq.dev
              pkgs.treefmt

              pkgs.nixd
              pkgs.statix
              pkgs.deadnix
              pkgs.treefmt
              # pkgs.nixfmt-rs

            ];

            shellHook = ''
              echo "Welcome to Sygnal dev shell"
              export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:${pkgs.postgresql}/lib
              export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:${pkgs.libzip}/lib
              export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:${pkgs.bzip2}/lib
              export LIBRARY_PATH=$LIBRARY_PATH:${pkgs.bzip2}/lib
              export NIX_LDFLAGS="$NIX_LDFLAGS -L${pkgs.bzip2}/lib"
            '';

            NIX_CONFIG = "extra-experimental-features = nix-command flakes";
          };
          # extra = import ./shell.nix {inherit pkgs;};
        }
      );

      apps = eachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          refresh = self.packages.${system}.default.config.lock.refresh;
        in
        {
          update-lock = {
            type = "app";
            program = "${pkgs.writeShellScript "update-lock" ''
              export PATH="${pkgs.git}/bin:${pkgs.cabal-install}/bin:$PATH"
              exec ${nixpkgs.lib.getExe refresh}
            ''}";
          };
        }
      );
      checks = eachSystem (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          test = pkgs.testers.runNixOSTest {
            name = "config test";

            nodes.machine =
              { ... }:
              {
                imports = with self; [
                  nixosModules.default
                  (
                    { ... }:
                    {
                      services.sygnal.enable = true;

                      services.sygnal.accFile = "${pkgs.writeText "acc.json" ''
                          put your json here
                        ''}";



                      system.stateVersion = "26.05";
                    }
                  )
                ];
              };

            node = {
              # since we are using an overlay, we must make pkgs writable
              pkgsReadOnly = false;
            };

            # disable only when working on testScript
            skipTypeCheck = true;

            testScript = builtins.readFile ./test.py;
          };

        }
      );

      nixosModules.default = import ./module.nix self;
    };
}
