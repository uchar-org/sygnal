{-# LANGUAGE OverloadedStrings #-}

module Server (run) where

import API
import Config
import Control.Concurrent.STM (newTVarIO)
import Control.Exception (SomeException, bracket, catch)
import Data.ByteString qualified as BS
import Data.IORef (atomicModifyIORef, newIORef)
import Data.Map.Strict qualified as Map
import Katip
import Network.HTTP.Types (hContentType, status500)
import Network.Wai (Application, Middleware, getRequestBodyChunk, rawPathInfo, responseLBS, setRequestBodyChunks)
import Network.Wai.Handler.Warp (defaultSettings, runSettings, setHost, setMaximumBodyFlush, setPort, setTimeout)
import Options.Generic
import Provider (makeProvider)
import Sygnal.Logger (LogFormat (..), initLogging, logDebug, logError, logInfo)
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

rawNotifyLogger :: (?logEnv :: LogEnv) => Middleware
rawNotifyLogger app req respond
  | rawPathInfo req == "/_matrix/push/v1/notify" = do
      body <- readFullBody
      runKatipContextT ?logEnv (mempty :: LogContexts) "RAW_REQUEST /_matrix/push/v1/notify: "
        $ logDebug
        $ logStr
        $ "RAW_NOTIFY_DATA: " <> show body
      ref <- newIORef body
      let req' = setRequestBodyChunks (atomicModifyIORef ref (\b -> (BS.empty, b))) req
      app req' respond
  | otherwise = app req respond
 where
  readFullBody = go []
  go chunks = do
    chunk <- getRequestBodyChunk req
    if BS.null chunk then pure (BS.concat (reverse chunks)) else go (chunk : chunks)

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
  bracket (initLogging "development" Json) closeScribes $ \le ->
    let ?logEnv = le
     in runKatipContextT ?logEnv (mempty :: LogContexts) "server" $ do
          logInfo "Loading configuration"
          cn <- liftIO (loadConfig op.cfg)
          case cn of
            Failure _ -> logError "Failed to load config"
            Success _ c -> do
              logInfo $ logStr $ "Applicatio configuration" <> show c
              providerMap <- liftIO (traverse makeProvider c.apps)
              recentNotifs <- liftIO (newTVarIO Map.empty)
              logInfo $ logStr $ "Starting on port " <> show c.port
              let env = AppEnv{providers = providerMap, recentNotifs = recentNotifs}
                  settings =
                    setPort c.port
                      $ setHost "127.0.0.1"
                      $ setTimeout 60
                      $ setMaximumBodyFlush (Just 1024)
                      $ defaultSettings
              liftIO $ runSettings settings (catchExceptions (runApi env))
