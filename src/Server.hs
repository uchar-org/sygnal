{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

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

catchExceptions :: LogEnv -> Application -> Application
catchExceptions le app req res =
  app req res `catch` \(ex :: SomeException) ->
    runKatipContextT le (mempty :: LogContexts) "server" $ do
      $(logTM) ErrorS (logStr ("Unhandled exception: " <> show ex))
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
  bracket initLog closeScribes $ \le ->
    runKatipContextT le (mempty :: LogContexts) "server" $ do
      $(logTM) InfoS "Loading configuration"
      cn <- liftIO (loadConfig op.cfg)
      case cn of
        Failure _ -> $(logTM) ErrorS "Failed to load config"
        Success _ c -> do
          providerMap <- liftIO (traverse (makeProvider le) c.apps)
          $(logTM) InfoS (logStr ("Starting on port " <> show c.port))
          let env = AppEnv{providers = providerMap, logEnv = le}
              settings = setPort c.port $ setHost "*" defaultSettings
          liftIO $ runSettings settings (catchExceptions le (runApi env))

initLog :: IO LogEnv
initLog = do
  scribe <- mkHandleScribe ColorIfTerminal stdout (permitItem DebugS) V2
  le <- initLogEnv "sygnal" "development"
  registerScribe "stdout" scribe defaultScribeSettings le
