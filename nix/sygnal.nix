{
  mkDerivation,
  aeson,
  aeson-pretty,
  async,
  base,
  bytestring,
  containers,
  crypton,
  crypton-x509,
  crypton-x509-store,
  crypton-x509-system,
  directory,
  filepath,
  http-api-data,
  http-client,
  http-client-tls,
  http-media,
  http-types,
  http2,
  jose,
  katip,
  lens,
  lib,
  memory,
  mtl,
  network,
  optparse-generic,
  servant,
  servant-client,
  servant-client-core,
  servant-server,
  stm,
  tasty,
  tasty-golden,
  text,
  time,
  tls,
  toml-parser,
  transformers,
  wai,
  warp,
}:
mkDerivation {
  pname = "Sygnal";
  version = "0.1.0.0";
  src = ./..;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    aeson
    async
    base
    bytestring
    containers
    crypton
    crypton-x509
    crypton-x509-store
    crypton-x509-system
    filepath
    http-api-data
    http-client
    http-client-tls
    http-media
    http-types
    http2
    jose
    katip
    lens
    memory
    mtl
    network
    optparse-generic
    servant
    servant-client
    servant-client-core
    servant-server
    stm
    text
    time
    tls
    toml-parser
    transformers
    wai
    warp
  ];
  executableHaskellDepends = [ base ];
  testHaskellDepends = [
    aeson
    aeson-pretty
    base
    bytestring
    directory
    filepath
    tasty
    tasty-golden
  ];
  homepage = "https://git.oss.uzinfocom.uz/uchar/Sygnal";
  license = lib.meta.getLicenseFromSpdxId "BSD-3-Clause";
  mainProgram = "sygnal";
}
