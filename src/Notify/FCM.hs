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
  , FcmSendError (..)
  , FcmErrorCode (..)
  , sendPush
  ) where

import Data.Aeson
import Data.Text (Text)
import Network.HTTP.Client (Manager)
import Servant.API
import Servant.API.Generic
import Servant.Client
import Servant.Client.Generic (genericClientHoist)

-- Strip the 2-char field prefix, convert to snake_case, omit Nothing fields.
fcmOptions :: Options
fcmOptions =
  defaultOptions
    { fieldLabelModifier = camelTo2 '_' . drop 2
    , omitNothingFields = True
    }

data AndroidNotification = AndroidNotification
  { anTitle :: !Text
  , anBody :: !Text
  }
  deriving (Generic, Show)

instance ToJSON AndroidNotification where
  toJSON = genericToJSON fcmOptions

data AndroidConfig = AndroidConfig
  { acPriority :: !Text
  -- ^ "NORMAL" | "HIGH"
  , acTtl :: !(Maybe Text)
  -- ^ e.g. "3600s"
  }
  deriving (Generic, Show)

instance ToJSON AndroidConfig where
  toJSON = genericToJSON fcmOptions

{- | The message object as FCM v1 expects it. `token` targets a single
registered device; swap for `topic` or `condition` for group sends.
-}
data FcmMessage = FcmMessage
  { fmToken :: !Text
  , fmNotification :: !(Maybe AndroidNotification)
  , fmAndroid :: !(Maybe AndroidConfig)
  , fmData :: !(Maybe Object)
  }
  deriving (Generic, Show)

instance ToJSON FcmMessage where
  toJSON = genericToJSON fcmOptions

-- | FCM v1 wraps the message in a top-level object: {"message": {...}}
newtype SendRequest = SendRequest {srMessage :: FcmMessage}
  deriving (Generic, Show)

instance ToJSON SendRequest where
  toJSON = genericToJSON fcmOptions

newtype SendResponse = SendResponse {respName :: Text}
  deriving (Generic, Show)

instance FromJSON SendResponse where
  parseJSON =
    genericParseJSON
      defaultOptions
        { fieldLabelModifier = camelTo2 '_' . drop 4
        }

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

fcmBaseUrl :: BaseUrl
fcmBaseUrl =
  BaseUrl Https "fcm.googleapis.com" 443 ""

-- ---------------------------------------------------------------------
-- Error types
-- ---------------------------------------------------------------------

data FcmErrorCode
  = FcmUnregistered
  | FcmInvalidArgument
  | FcmSenderIdMismatch
  | FcmQuotaExceeded
  | FcmUnavailable
  | FcmInternal
  | FcmThirdPartyAuthError
  | FcmPermissionDenied
  | FcmUnknown Text
  deriving (Show)

data FcmSendError
  = -- | Pushkey should be rejected
    FcmPermanent FcmErrorCode
  | -- | Transient; caller should retry later
    FcmTemporary FcmErrorCode
  | -- | Connectivity or unexpected HTTP error
    FcmNetwork ClientError
  deriving (Show)

-- Parses: {"error": {"status": "UNREGISTERED", ...}}
newtype FcmStatusCode = FcmStatusCode Text

instance FromJSON FcmStatusCode where
  parseJSON = withObject "FcmErrorWrapper" $ \top ->
    withObject "error" (\err -> FcmStatusCode <$> err .: "status")
      =<< top .: "error"

knownClientError :: ClientError -> FcmSendError
knownClientError err@(FailureResponse _ resp) =
  case decode (responseBody resp) of
    Just (FcmStatusCode s) -> classifyStatus s
    Nothing -> FcmNetwork err
knownClientError err = FcmNetwork err

classifyStatus :: Text -> FcmSendError
classifyStatus = \case
  "UNREGISTERED" -> FcmPermanent FcmUnregistered
  "INVALID_ARGUMENT" -> FcmPermanent FcmInvalidArgument
  "SENDER_ID_MISMATCH" -> FcmPermanent FcmSenderIdMismatch
  "QUOTA_EXCEEDED" -> FcmTemporary FcmQuotaExceeded
  "UNAVAILABLE" -> FcmTemporary FcmUnavailable
  "INTERNAL" -> FcmTemporary FcmInternal
  "THIRD_PARTY_AUTH_ERROR" -> FcmTemporary FcmThirdPartyAuthError
  "PERMISSION_DENIED" -> FcmTemporary FcmPermissionDenied
  other -> FcmTemporary (FcmUnknown other)

-- ---------------------------------------------------------------------
-- Sending
-- ---------------------------------------------------------------------

sendPush :: Manager -> Text -> Text -> FcmMessage -> IO (Either FcmSendError SendResponse)
sendPush manager projectId accessToken msg = do
  let env = mkClientEnv manager fcmBaseUrl
      bearer = "Bearer " <> accessToken
  result <- runClientM (send fcmClient projectId bearer (SendRequest msg)) env
  pure $ case result of
    Right resp -> Right resp
    Left err -> Left (knownClientError err)
