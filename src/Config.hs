{-# LANGUAGE DerivingVia #-}
{-# LANGUAGE OverloadedStrings #-}

{- HLINT ignore "Use newtype instead of data" -}

module Config where

import Data.ByteString qualified as BS
import Data.Kind (Type)
import Data.Map.Strict (Map)
import Data.Maybe (fromMaybe)
import Data.Text (Text, unpack)
import Data.Text.Encoding (decodeUtf8)
import GHC.Generics (Generic)
import Toml qualified
import Toml.Schema (FromValue (fromValue), optKey, parseTableFromValue, reqKey)
import Toml.Schema.Generic (GenericTomlTable (..))
import Toml.Schema.Matcher (Result (..))
import Types (AppId)

type Config :: Type
data Config = Config
  { port :: !Int
  , apps :: !(Map AppId ProviderConfig)
  }
  deriving (Eq, Generic, Show)
  deriving (FromValue) via GenericTomlTable Config

data GcmConfig = GcmConfig
  { projectId :: !Text
  , serviceAccountFile :: !Text
  , inflightLimit :: !(Maybe Int)
  }
  deriving (Eq, Show)

data ApnsConfig = ApnsConfig
  { apnsKeyFile :: !Text
  , apnsKeyId :: !Text
  , apnsTeamId :: !Text
  , apnsBundleId :: !Text
  , apnsSandbox :: !Bool
  , apnsSendBadgeCounts :: !Bool
  , apnsVoip :: !Bool
  , apnsInflightLimit :: !(Maybe Int)
  }
  deriving (Eq, Show)

data WebPushConfig = WebPushConfig
  { wpVapidPrivateKey :: !Text
  , wpVapidPublicKey :: !Text
  , wpVapidContactEmail :: !Text
  , wpAllowedEndpoints :: !Text
  , wpTtl :: !Int
  , wpInflightLimit :: !(Maybe Int)
  }
  deriving (Eq, Show)

data ProviderConfig
  = Gcm !GcmConfig
  | Apns !ApnsConfig
  | WebPush !WebPushConfig
  deriving (Eq, Show)

instance FromValue ProviderConfig where
  fromValue = parseTableFromValue $ do
    ty <- reqKey "type"
    case (ty :: Text) of
      "gcm" -> do
        ver <- optKey "api_version"
        case (ver :: Maybe Text) of
          Just v | v /= "v1" -> fail ("unsupported gcm api_version: " <> unpack v <> ", only v1 supported")
          _ -> pure ()
        Gcm <$> parseGcm
      "apns" -> Apns <$> parseApns
      "webpush" -> WebPush <$> parseWebPush
      other -> fail ("unknown provider type: " <> unpack other)
   where
    parseGcm =
      GcmConfig
        <$> reqKey "project_id"
        <*> reqKey "service_account_file"
        <*> optKey "inflight_request_limit"
    parseApns =
      ApnsConfig
        <$> reqKey "key_file"
        <*> reqKey "key_id"
        <*> reqKey "team_id"
        <*> reqKey "bundle_id"
        <*> (fromMaybe False <$> optKey "sandbox")
        <*> (fromMaybe True <$> optKey "send_badge_counts")
        <*> (fromMaybe False <$> optKey "voip")
        <*> optKey "inflight_request_limit"
    parseWebPush =
      WebPushConfig
        <$> reqKey "vapid_private_key"
        <*> reqKey "vapid_public_key"
        <*> reqKey "vapid_contact_email" -- default prefix for email "mailto:"
        <*> reqKey "allowed_endpoints"
        -- ```yaml
        -- allowed_endpoints:
        --     - "updates.push.services.mozilla.com"
        --     - "fcm.googleapis.com"
        --     - "*.notify.windows.com"
        -- ```
        -- DEFAULT time-to-live of 15 minuts for webpush, but you can adjust this by setting the `ttl: <number of seconds>` configuration option for the pusher

        -- DEFAULT_MAX_CONNECTIONS = 20
        -- DEFAULT_TTL = 15 * 60  # in seconds
        -- # Max payload size is 4096
        -- MAX_BODY_LENGTH = 1000
        -- MAX_CIPHERTEXT_LENGTH = 2000

        <*> reqKey "ttl"
        <*> optKey "inflight_request_limit"

loadConfig :: FilePath -> IO (Result Toml.DecodeError Config)
loadConfig filepath = do
  putStrLn ("Configuration loaded from: " <> filepath)
  Toml.decode' . decodeUtf8 <$> BS.readFile filepath
