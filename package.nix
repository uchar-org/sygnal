{
  pkgs ? import <nixpkgs>,
  hpkgs,
  hlib,
  ...
}:
pkgs.haskell.lib.overrideCabal (hpkgs.callCabal2nix "relago-server" ./. {}) (old: {
  doCheck = true;
  doHaddock = false;
  enableLibraryProfiling = false;
  enableExecutableProfiling = false;

  # buildTools = (old.buildTools or []) ++ [ pkgs.makeWrapper ];

  # postInstall = (old.postInstall or "") + ''
  #   wrapProgram $out/bin/relago-server \
  #     --set PATH ${pkgs.lib.makeBinPath [ pkgs.gnupg pkgs.coreutils ]}
  # '';

  extraLibraries = [
    hpkgs.cabal-install
    hpkgs.haskell-language-server
    hpkgs.fourmolu
    hpkgs.hlint
    hpkgs.implicit-hie
    hpkgs.ghcid
    hpkgs.ghc
    hpkgs.cabal-add
    hpkgs.hpack
    hpkgs.bindings-libzip
    hpkgs.bzlib
    hpkgs.bzlib-conduit
    hpkgs.bzip2-clib
    hpkgs.postgresql-libpq
    hpkgs.postgresql-libpq-configure
    # hpkgs.cabal-hoogle
    # hpkgs.bzip2-clib

    pkgs.haskellPackages.cabal-fmt

    pkgs.zlib
    pkgs.zlib.dev
    pkgs.libz
    pkgs.pkg-config
    pkgs.xz
    pkgs.bzip2
    pkgs.libzip
    pkgs.gpgme
    pkgs.gnupg
    pkgs.libpq.pg_config
    pkgs.libpq.dev
  ];

  postInstall = ''
    export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:${pkgs.postgresql}/lib
    export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:${pkgs.libzip}/lib
    export LIBRARY_PATH=$LIBRARY_PATH:${pkgs.bzip2}/lib
    export LIBRARY_PATH=$LIBRARY_PATH:${pkgs.gnupg}/lib
    export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:${pkgs.gnupg}/lib
    export LIBRARY_PATH=$LIBRARY_PATH:${pkgs.gpgme}/lib
    export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:${pkgs.gpgme}/lib
  '';
})
