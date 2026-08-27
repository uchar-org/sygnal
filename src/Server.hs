{-# LANGUAGE OverloadedStrings #-}

module Server (run) where

import API
import Config
import Control.Exception (SomeException, catch)
import Network.HTTP.Types (hContentType, status500)
import Network.Wai (Application, responseLBS)
import Network.Wai.Handler.Warp (defaultSettings, runSettings, setHost, setPort)
import Options.Generic
import Provider (makeProvider)
import Sygnal.Prelude
import System.IO (BufferMode (..), hPutStrLn, hSetBuffering, stderr, stdout)
import Toml.Schema.Matcher (Result (..))

type Options :: Type -> Type
newtype Options w = Options
  { cfg :: w ::: FilePath <?> "Config file path" <#> "c"
  }
  deriving stock (Generic)

deriving anyclass instance ParseRecord (Options Wrapped)
deriving stock instance Show (Options Unwrapped)

catchExceptions :: Application -> Application
catchExceptions app req res =
  app req res `catch` \(ex :: SomeException) -> do
    hPutStrLn stderr ("Unhandled exception: " <> show ex)
    res
      $ responseLBS
        status500
        [(hContentType, "application/json")]
        "{\"errcode\":\"M_UNKNOWN\",\"error\":\"Internal server error\"}"

run :: IO ()
run = do
  hSetBuffering stdout LineBuffering
  hSetBuffering stderr LineBuffering
  (op :: Options Unwrapped) <- unwrapRecord "Matrix push-gateway application"
  putStrLn "Application ready to start"
  cn <- loadConfig op.cfg
  case cn of
    Success _ c -> do
      providerMap <- traverse makeProvider c.apps
      let env = AppEnv providerMap
          settings = setPort c.port $ setHost "*" defaultSettings
      runSettings settings (catchExceptions (runApi env))
    Failure _ -> putStrLn "Failed to load config"
