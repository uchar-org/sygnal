{-# LANGUAGE OverloadedStrings #-}

module API where

import API.Util (errorFormatters)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (pack)
import Data.Unique (hashUnique, newUnique)
import Provider (Provider, dispatch)
import Servant
import Servant.Server.Generic
import Sygnal.Prelude
import Types

newtype AppEnv = AppEnv {providers :: Map AppId Provider}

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
dispatchDevice env n device =
  case Map.lookup (appId device) (providers env) of
    Nothing -> pure [pushkey device]
    Just p -> do
      reqId <- liftIO (pack . show . hashUnique <$> newUnique)
      res <- liftIO (dispatch p n device reqId)
      case res of
        Processed r -> pure r
        TemporaryFailure _ -> throwError err502
        InternalFailure _ -> throwError err500

runApi :: AppEnv -> Application
runApi env =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant (apiHandlers env))
