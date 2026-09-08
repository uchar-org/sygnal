{-# LANGUAGE OverloadedStrings #-}

module API where

import API.Util (errorFormatters)
import Data.ByteString.Char8 qualified as BC
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (pack)
import Data.Unique (hashUnique, newUnique)
import Katip
import Provider (Provider, dispatch)
import Servant
import Servant.Server.Generic
import Sygnal.Logger (logDebug, logError, logInfo, logWarn, noLeakLog)
import Sygnal.Prelude
import Types

data AppEnv = AppEnv
  { providers :: !(Map AppId Provider)
  }

type API :: Type -> Type
data API route = MkAPI
  { health :: route :- "health" :> Get '[JSON] Integer
  , notify
      :: route
        :- "_matrix"
          :> "push"
          :> "v1"
          :> "notify"
          :> ReqBody '[JSON] PushNotification
          :> Post '[JSON] NotifyRes
  }
  deriving stock (Generic)

apiHandlers :: (?logEnv :: LogEnv) => AppEnv -> API AsServer
apiHandlers env =
  MkAPI
    { health = pure 1
    , notify = notify' env
    }

notify' :: (?logEnv :: LogEnv) => AppEnv -> PushNotification -> Handler NotifyRes
notify' env (PushNotification n) = do
  rejectedPerDevice <- traverse (dispatchDevice env n) (devices n)
  pure (NotifyRes (concat rejectedPerDevice))

dispatchDevice :: (?logEnv :: LogEnv) => AppEnv -> Notification -> Device -> Handler [Text]
dispatchDevice env n device = withLog "api" $ do
  reqId <- liftIO (pack . show . hashUnique <$> newUnique)
  katipAddContext (sl "app_id" (device.appId) <> sl "pushkey" (noLeakLog 8 (device.pushkey)) <> sl "req_id" reqId) $ do
    logDebug $ logStr $ "CONTENT_Notification: " <> show n{devices = maskPushkey <$> (n.devices)}
    case Map.lookup (appId device) (providers env) of
      Nothing -> do
        logWarn "Unknown appId and device rejected"
        pure [pushkey device]
      Just p -> do
        logDebug "Dispatching"
        res <- liftIO (dispatch p n device reqId)
        case res of
          Processed [] -> do
            logInfo "Delivered"
            pure []
          Processed rejected -> do
            logWarn $ logStr $ "Rejected: " <> show (map (noLeakLog 8) rejected)
            pure rejected
          TemporaryFailure (Just retryAfter) -> do
            logWarn $ logStr $ "Temporary failure, retry-after=" <> show retryAfter
            throwError err502{errHeaders = [("Retry-After", BC.pack (show retryAfter))]}
          TemporaryFailure Nothing -> do
            logWarn "Temporary failure"
            throwError err502
          InternalFailure msg -> do
            logError $ logStr $ "Internal failure: " <> msg
            throwError err500

maskPushkey :: Device -> Device
maskPushkey d = d{pushkey = noLeakLog 8 d.pushkey}

withLog :: (?logEnv :: LogEnv) => Namespace -> KatipContextT Handler a -> Handler a
withLog ns = runKatipContextT ?logEnv (mempty :: LogContexts) ns

runApi :: (?logEnv :: LogEnv) => AppEnv -> Application
runApi env =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant (apiHandlers env))
