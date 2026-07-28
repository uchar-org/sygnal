{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

{- HLINT ignore "Use newtype instead of data" -}

module Notify.FCM
  ( FcmMessage (..)
  , AndroidConfig (..)
  , AndroidNotification (..)
  , SendRequest (..)
  , SendResponse (..)
  , FcmApi (..)
  , sendPush
  ) where

import Data.Aeson
import Data.Text (Text)
import Network.HTTP.Client.TLS (newTlsManager)
import Servant.API
import Servant.API.Generic
import Servant.Client
import Servant.Client.Generic (genericClientHoist)

data AndroidNotification = AndroidNotification
  { anTitle :: Text
  , anBody :: Text
  }
  deriving (Generic, Show)

instance ToJSON AndroidNotification where
  toJSON n =
    object
      [ "title" .= anTitle n
      , "body" .= anBody n
      ]

data AndroidConfig = AndroidConfig
  { acPriority :: Text
  -- ^ "NORMAL" | "HIGH"
  , acTtl :: Maybe Text
  -- ^ e.g. "3600s"
  }
  deriving (Generic, Show)

instance ToJSON AndroidConfig where
  toJSON c =
    object
      $ ["priority" .= acPriority c]
        <> maybe [] (\ttl -> ["ttl" .= ttl]) (acTtl c)

{- | The message object as FCM v1 expects it. `token` targets a single
registered device; swap for `topic` or `condition` for group sends.
-}
data FcmMessage = FcmMessage
  { fmToken :: Text
  , fmNotification :: Maybe AndroidNotification
  , fmAndroid :: Maybe AndroidConfig
  , fmData :: Maybe [(Key, Text)]
  }
  deriving (Generic, Show)

instance ToJSON FcmMessage where
  toJSON m =
    object
      $ ["token" .= fmToken m]
        <> maybe [] (\n -> ["notification" .= n]) (fmNotification m)
        <> maybe [] (\a -> ["android" .= a]) (fmAndroid m)
        <> maybe [] (\d -> ["data" .= object [k .= v | (k, v) <- d]]) (fmData m)

-- | FCM v1 wraps the message in a top-level object: {"message": {...}}
newtype SendRequest = SendRequest {srMessage :: FcmMessage}

instance ToJSON SendRequest where
  toJSON (SendRequest m) = object ["message" .= m]

newtype SendResponse = SendResponse {respName :: Text}
  deriving (Generic, Show)

instance FromJSON SendResponse where
  parseJSON = withObject "SendResponse" $ \o ->
    SendResponse <$> o .: "name"

data FcmApi mode = FcmApi
  { send
      :: mode
        :- "v1"
          :> "projects"
          :> Capture "projectId" Text
          :> "messages:send"
          :> Header' '[Required, Strict] "Authorization" Text
          :> ReqBody '[JSON] SendRequest
          :> Post '[JSON] SendResponse
  }
  deriving (Generic)

fcmClient :: FcmApi (AsClientT ClientM)
fcmClient = genericClientHoist id

-- ---------------------------------------------------------------------
-- Running it
-- ---------------------------------------------------------------------

fcmBaseUrl :: BaseUrl
fcmBaseUrl =
  BaseUrl Https "fcm.googleapis.com" 443 ""

sendPush :: Text -> Text -> FcmMessage -> IO (Either ClientError SendResponse)
sendPush projectId accessToken msg = do
  manager <- newTlsManager
  let env = mkClientEnv manager fcmBaseUrl
      bearer = "Bearer " <> accessToken
  runClientM (send fcmClient projectId bearer (SendRequest msg)) env

-- ---------------------------------------------------------------------
-- usage
-- ---------------------------------------------------------------------
--
-- >>> let msg = FcmMessage
--        { fmToken = "<device-registration-token>"
--        , fmNotification = Just (AndroidNotification "Hello" "From your own server")
--        , fmAndroid = Just (AndroidConfig "HIGH" (Just "3600s"))
--        , fmData = Nothing
--        }
-- >>> sendPush "your-firebase-project-id" accessToken msg
