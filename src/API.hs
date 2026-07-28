{-# LANGUAGE AllowAmbiguousTypes #-}
{-# LANGUAGE ConstraintKinds #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE TypeOperators #-}
{-# LANGUAGE UndecidableInstances #-}
{- HLINT ignore "Use newtype instead of data" -}

module API where

import API.Util (errorFormatters)
import Sygnal.Prelude
import Types
import Servant
import Servant.Server.Generic
import Data.Aeson (encodeFile)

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

apiHandlers :: API AsServer
apiHandlers =
  MkAPI
    { health = heal
    , notify = notify'
    }

heal :: Handler Integer
heal =
  return 1

notify' :: PushNotification -> Handler NotifyRes
notify' pn = do
  liftIO $ print pn
  liftIO $ encodeFile "./cn1.json" pn
  pure (NotifyRes{rejected = []})

runApi :: Application
runApi =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant $ apiHandlers)
