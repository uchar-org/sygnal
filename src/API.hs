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
          { fmToken = "erHWvkayQX-HaIEbVhDRmg:APA91bHopCg1pjh59yidzRET--CV2TnZXkx35Wpwz7svhAxK3B23BPIXIZ8njh0CwPgJMt9pLd3Q-C9JcnaAHZm1__GqcWNuNx_MdwNvwxMokOxI86iL66g"
          , fmNotification = Just (AndroidNotification "Hello" "From your own server")
          , fmAndroid = Just (AndroidConfig "HIGH" (Just "3600s"))
          , fmData = Nothing
          }
  rr <- liftIO $ sendPush "personal-finance-335b1" accessToken msg

  liftIO $ print rr
  pure (NotifyRes{rejected = []})

runApi :: Application
runApi =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant $ apiHandlers)


accessToken:: Text
accessToken = "ya29.c.c0AZ4bNpZCoIYb3ZPBr_VlMjej24M_Hk84RfDZP56D2dRVImnpMD9uX5SwQj2VIIghOV84rR045NaaNrrRf7hdxoyMQ3BkAGNHQpCQWL86aOeDdg8H-OXiJBwNXtbr7s2tXzvmpAdds5iP1mJrzDEU826PekIfu5FlWd7kKlPAT40G1TYSyeRE9m3m4XMNLLbRQ7KYPZHN0BKvHt9hlpG6x5pRoK3pfXwP9CKYDIfcS0oJBbWKCPQg8xQll0DYE5My_EGGUm32RhcolushPjGLKRH6W8NvGLklxU8kacK0Qh05y-1Dau2TQl0jKYzol12mzSwllMl2k5L33akgnF6Md0_QxjL3vHw6o1qNsfd4IfEB_isCRsZHXKPVL385Cu4Wny9aV-de3OcOBqIse-3cXuh-j6vlrF9dfvwvn1n3jklQZ5qs4IMFRm9FROaZl5Ifqsb_FRfc9WzhSjJwg4Xi4aYXlVv2-wxyY8ZmZMs8U_xfc1huqMR53Vfob3QyZn0bmln7iZYmUV0XYzhIBdsq8omYZO5nwnWRtJm4qg4JZ7hkzslgqsvzh8z1v9lQI2zln1JmatSbSWjv5-q-XWVav-W02Snm1h2Fozb_yqJoOiYahttJbI2u9XxpsMgI6UVxUmRY1bnyiO5hV34tI2XtxQ6hSropS9FBty1r-6OX8Y-02pjXeJr2fau-msx05kj2VsBwd_bxnMisoVOIn2UJtleXjQ1r8YVwMUpsr0o-lB8MBk_qc84eIYaevaulUIr4J04av5wQbjlg7ldloW_kOetS9x0VpmiWRcZ3lSspSwfQd-7O53uvOuvZ6jzdFMYrk1t-ceRFwknkpUOojr3BoOaVw8u6i2W2kpvfOzhw6r2VFVIavJnQejOFziUulnlcBYzMutZm9Scs8XkXZX27hO_VZxesSY9S13Slga2wojVw7lgMuSsW2jtY4U7nZyy5RS1clbbr9vZjy8eWZxetU-rkBJlsJ1aymdmavd8ijtQMoB44SFnXX30"
