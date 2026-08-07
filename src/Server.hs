{-# LANGUAGE OverloadedStrings #-}

module Server (run) where

import Control.Exception (SomeException, catch)
-- import Control.Monad.Logger (runStdoutLoggingT)
-- import Data.Text qualified as T
-- import Data.Text.Encoding (encodeUtf8)
-- import Database.Persist.Postgresql (createPostgresqlPool)
import API
import Config
import Sygnal.Prelude
-- import Network.HTTP.Client.TLS (newTlsManager)
import Network.HTTP.Types (hContentType, status500)
import Network.Wai (responseLBS)
import Network.Wai.Handler.Warp (defaultSettings, runSettings, setHost, setPort)
import Options.Generic
import Servant
-- import Servant.Client (mkClientEnv, parseBaseUrl)
import System.IO (BufferMode (..), hSetBuffering, stderr, stdout)
import Toml.Schema.Matcher (Result (..))
import Notify.FCMAuth (loadServiceAccount, getAccessToken)
import Types (AppId)
import Sygnal.Pushkin (Pushkin)
import Sygnal.Fcm (makeGcmPushkin)
import Data.Map as Map ( toList )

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
    print $ "Unhandled exception: " <> show ex
    res
      $ responseLBS
        status500
        [(hContentType, "application/json")]
        mempty

-- setFcmCreds :: TVar (Maybe (AccessToken, UTCTime)) -> ServiceAccount -> IO AccessToken
-- setFcmCreds :: IO ()
-- setFcmCreds = do
--   sa <- loadServiceAccount "/home/rec/workspace/xinux/Sygnal/acc.json"
--   rr <- getAccessToken sa
--   print rr
--   pure ()

makePushkin :: AppId -> PushkinConfig -> IO Pushkin
makePushkin appId (Gcm cfg) = makeGcmPushkin appId cfg

buildPushkin :: (AppId, PushkinConfig) -> IO (AppId, Pushkin)
buildPushkin (appId, cfg) = do
  pushkin <- makePushkin appId cfg
  pure (appId, pushkin)

run :: IO ()
run = do
  hSetBuffering stdout LineBuffering
  hSetBuffering stderr LineBuffering
  (op :: Options Unwrapped) <- unwrapRecord "Matrix push-gateway application"
  putStrLn "Application ready to start"
  -- setFcmCreds
  cn <- loadConfig op.cfg
  case cn of
    Success _ c -> do
      pairs <- traverse buildPushkin (Map.toList c.apps) -- traverce = mapM? mapM restricted Monad
      let env = AppEnv pairs
          settings = setPort c.port $ setHost "*" defaultSettings
      runSettings settings (catchExceptions (runApi env))
    Failure _ -> putStrLn "Failed to load config"
