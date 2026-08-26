{-# LANGUAGE AllowAmbiguousTypes #-}
{-# LANGUAGE ConstraintKinds #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}
{-# LANGUAGE UndecidableInstances #-}

{- HLINT ignore "Use newtype instead of data" -}

module API where

import API.Util (errorFormatters)
import Servant
import Servant.Server.Generic
import Sygnal.Prelude
import Sygnal.Pushkin
import Types
import State

data AppEnv = AppEnv {pushkins :: [(AppId, Pushkin)]}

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
-- apiHandlers :: (AppState) => API AsServer
apiHandlers env =
  MkAPI
    { health = heal
    , notify = notify' env
    }

heal :: Handler Integer
heal =
  return 1

notify' :: AppEnv -> PushNotification -> Handler NotifyRes
-- notify' :: (AppState) => PushNotification -> Handler NotifyRes
notify' env (PushNotification n) = do
  rejectedPerDevice <- traverse (dispatchDevice env n) (devices n)
  pure (NotifyRes (concat rejectedPerDevice))

-- runApi :: (AppState) => Application
runApi :: AppEnv -> Application
runApi env =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant (apiHandlers env))

dispatchDevice :: AppEnv -> Notification -> Device -> Handler [Text]
-- dispatchDevice :: (AppState) => Notification -> Device -> Handler [Text]
dispatchDevice env n device =
  case lookup (appId device) (pushkins env) of
    Nothing -> pure [pushkey device]
    Just p -> do
      res <- liftIO (dispatch p n device (NotificationContext "req"))
      case res of
        Processed pk -> pure [] -- need to return pk
        TemporaryFailure _ -> throwError err502 -- it is equal to "error 502"?
        InternalFailure _ -> throwError err500
