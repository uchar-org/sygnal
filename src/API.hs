{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module API where

import API.Util (errorFormatters)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (pack)
import Data.Unique (hashUnique, newUnique)
import Katip
import Provider (Provider, dispatch)
import Servant
import Servant.Server.Generic
import Sygnal.Prelude
import Types

data AppEnv = AppEnv
  { providers :: !(Map AppId Provider)
  , logEnv :: !LogEnv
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

apiHandlers :: AppEnv -> API AsServer
apiHandlers env =
  MkAPI
    { health = pure 1
    , notify = notify' env
    }

notify' :: AppEnv -> PushNotification -> Handler NotifyRes
notify' env (PushNotification n) = do
  rejectedPerDevice <- traverse (dispatchDevice env n) (devices n)
  pure (NotifyRes (concat rejectedPerDevice))

dispatchDevice :: AppEnv -> Notification -> Device -> Handler [Text]
dispatchDevice env n device = withLog env "api" $ do
  reqId <- liftIO (pack . show . hashUnique <$> newUnique)
  katipAddContext (sl "app_id" (device.appId) <> sl "pushkey" (noLeakLog 8 (device.pushkey)) <> sl "req_id" reqId) $ do
    case Map.lookup (appId device) (providers env) of
      Nothing -> do
        $(logTM) WarningS "Unknown appId and device rejected"
        pure [pushkey device]
      Just p -> do
        $(logTM) DebugS "Dispatching"
        res <- liftIO (dispatch p n device reqId)
        case res of
          Processed [] -> do
            $(logTM) InfoS "Delivered"
            pure []
          Processed rejected -> do
            $(logTM) WarningS (logStr ("Rejected: " <> show rejected))
            pure rejected
          TemporaryFailure delay -> do
            $(logTM) WarningS (logStr ("Temporary failure, retry-after=" <> show delay))
            throwError err502
          InternalFailure msg -> do
            $(logTM) ErrorS (logStr ("Internal failure: " <> msg))
            throwError err500

withLog :: AppEnv -> Namespace -> KatipContextT Handler a -> Handler a
withLog env ns = runKatipContextT (logEnv env) (mempty :: LogContexts) ns

-- | logs without leaking the full token.
noLeakLog :: Int -> Text -> Text
noLeakLog n t = pack (take n (show t)) <> "…"

runApi :: AppEnv -> Application
runApi env =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant (apiHandlers env))
