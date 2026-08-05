{-# LANGUAGE DerivingVia #-}
{-# LANGUAGE OverloadedStrings #-}

{- HLINT ignore "Use newtype instead of data" -}

module Config where

import Data.ByteString qualified as BS
import Data.Kind (Type)
import Data.Map.Strict (Map)
import Data.Text (Text, unpack)
import Data.Text.Encoding (decodeUtf8)
import GHC.Generics (Generic)
import Toml qualified
import Toml.Schema (FromValue (fromValue), parseTableFromValue, reqKey, optKey)
import Toml.Schema.Generic (GenericTomlTable (..))
import Toml.Schema.Matcher (Result (..))
import Types (AppId)

type Config :: Type
data Config = Config
  { port :: !Int
  , apps :: !(Map AppId PushkinConfig)
  -- , fcmToken :: !Text
  -- , dataDir :: !FilePath
  -- , database :: !Text
  -- , databasePoolSize :: !Int
  }
  deriving (Eq, Generic, Show)
  deriving (FromValue) via GenericTomlTable Config
-- deriving (FromValue, ToTable, ToValue) via GenericTomlTable Config

data GcmConfig = GcmConfig
  { projectId :: Text
  , serviceAccountFile :: Text
  , inflightLimit :: Maybe Int
  }
  deriving (Eq, Show)

data PushkinConfig = Gcm GcmConfig
  deriving (Eq, Show)
instance FromValue PushkinConfig where
  fromValue = parseTableFromValue $ do
    ty <- reqKey "type"
    case (ty :: Text) of
      "gcm" -> do
        ver <- optKey "api_version"
        case (ver :: Maybe Text) of
          Just v | v /= "v1" -> fail ("unsupported gcm api_version: " <> unpack v <> " only v1 supported")
          _ -> pure()
        Gcm <$> ( GcmConfig
                    <$> reqKey "project_id"
                    <*> reqKey "service_account_file"
                    <*> optKey "inflight_request_limit" )
      other -> fail ("unknown pushkin type: " <> unpack other)

loadConfig :: FilePath -> IO (Result Toml.DecodeError Config)
loadConfig filepath = do
  print $ "Configuration loaded from: " <> filepath
  Toml.decode' . decodeUtf8 <$> BS.readFile filepath
