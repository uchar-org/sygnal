{-# LANGUAGE OverloadedStrings #-}

module Server (run) where

import API
import Config
import Control.Exception (SomeException, bracket, catch)
import Katip
import Network.HTTP.Types (hContentType, status500)
import Network.Wai (Application, responseLBS)
import Network.Wai.Handler.Warp (defaultSettings, runSettings, setHost, setPort)
import Options.Generic
import Provider (makeProvider)
import Sygnal.Logger (LogFormat (..), initLogging, logError, logInfo, logDebug)
import Sygnal.Prelude
import System.IO (BufferMode (..), hSetBuffering, stderr, stdout)
import Toml.Schema.Matcher (Result (..))

type Options :: Type -> Type
newtype Options w = Options
  { cfg :: w ::: FilePath <?> "Config file path" <#> "c"
  }
  deriving stock (Generic)

deriving anyclass instance ParseRecord (Options Wrapped)
deriving stock instance Show (Options Unwrapped)

catchExceptions :: (?logEnv :: LogEnv) => Application -> Application
catchExceptions app req res =
  app req res `catch` \(ex :: SomeException) ->
    runKatipContextT ?logEnv (mempty :: LogContexts) "server" $ do
      logError $ logStr $ "Unhandled exception: " <> show ex
      liftIO
        $ res
        $ responseLBS
          status500
          [(hContentType, "application/json")]
          "{\"errcode\":\"M_UNKNOWN\",\"error\":\"Internal server error\"}"

run :: IO ()
run = do
  hSetBuffering stdout LineBuffering
  hSetBuffering stderr LineBuffering
  (op :: Options Unwrapped) <- unwrapRecord "Matrix push-gateway application"
  bracket (initLogging "development" Stdout) closeScribes $ \le ->
    let ?logEnv = le
     in runKatipContextT ?logEnv (mempty :: LogContexts) "server" $ do
          logInfo "Loading configuration"
          cn <- liftIO (loadConfig op.cfg)
          case cn of
            Failure _ -> logError "Failed to load config"
            Success _ c -> do
              logDebug $  logStr $ "Loading configuration" <> show c
              providerMap <- liftIO (traverse makeProvider c.apps)
              logInfo $ logStr $ "Starting on port " <> show c.port
              let env = AppEnv{providers = providerMap}
                  settings = setPort c.port $ setHost "*" defaultSettings
              liftIO $ runSettings settings (catchExceptions (runApi env))
