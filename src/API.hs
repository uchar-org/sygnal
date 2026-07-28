{-# LANGUAGE AllowAmbiguousTypes #-}
{-# LANGUAGE ConstraintKinds #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}
{-# LANGUAGE UndecidableInstances #-}

{- HLINT ignore "Use newtype instead of data" -}

module API where

import API.Util (errorFormatters)
import Data.Aeson (encodeFile)
import Notify.FCM
import Servant
import Servant.Server.Generic
import Sygnal.Prelude
import Types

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

  let msg =
        FcmMessage
          { fmToken = ""
          , fmNotification = Just (AndroidNotification "Hello" "From your own server")
          , fmAndroid = Just (AndroidConfig "HIGH" (Just "3600s"))
          , fmData = Nothing
          }
  rr <- liftIO $ sendPush "id" accessToken msg

  liftIO $ print rr
  pure (NotifyRes{rejected = []})

runApi :: Application
runApi =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant apiHandlers)


accessToken:: Text
accessToken = "token"
