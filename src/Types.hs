{- HLINT ignore "Use newtype instead of data" -}

module Types where

import Data.Aeson
import Data.Text
import GHC.Generics

data NotifyRes = NotifyRes {rejected :: ![Text]}
  deriving stock (Generic, Show)
  deriving anyclass (ToJSON)

data PushNotification = PushNotification {notification :: !Notification}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON)

data Notification = PushNotify
  { content :: !(Maybe Value)
  , counts :: !(Maybe Counts)
  , devices :: ![Device]
  , eventId :: !(Maybe Text)
  , prio :: !(Maybe Text)
  , roomAlias :: !(Maybe Text)
  , roomId :: !(Maybe Text)
  , roomName :: !(Maybe Text)
  , sender :: !(Maybe Text)
  , senderDisplayName :: !(Maybe Text)
  , userIsTarget :: !(Maybe Bool)
  , typeNotify :: !(Maybe Text) -- JSON key is "type" (keyword in Haskell)
  , membership :: !(Maybe Text)
  }
  deriving stock (Generic, Show)

instance FromJSON Notification where
  parseJSON =
    genericParseJSON
      defaultOptions
        { fieldLabelModifier = \case
            "typeNotify" -> "type"
            s -> camelTo2 '_' s
        }

data Counts = Counts
  { unread :: !(Maybe Int)
  , missedCalls :: !(Maybe Int)
  }
  deriving stock (Generic, Show)

instance FromJSON Counts where
  parseJSON = genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

data Device = Device
  { appId :: !Text
  , pushkey :: !Text
  , devData :: !(Maybe PusherData) -- JSON key is "data" (keyword in Haskell)
  , pushkeyTs :: !(Maybe Int)
  , tweaks :: !(Maybe Tweaks)
  }
  deriving stock (Generic, Show)

instance FromJSON Device where
  parseJSON =
    genericParseJSON
      defaultOptions
        { fieldLabelModifier = \case
            "devData" -> "data"
            s -> camelTo2 '_' s
        }

newtype Tweaks = Tweaks {sound :: Maybe Text}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON)

data PusherData = PusherData
  { format :: !(Maybe Text)
  , defaultPayload :: !(Maybe DefaultPayload)
  }
  deriving stock (Generic, Show)

instance FromJSON PusherData where
  parseJSON = genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

newtype DefaultPayload = DefaultPayload {cs :: Maybe Text}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON)

type AppId = Text

data DispatchResult
  = -- | Rejected pushkeys (empty = success)
    Processed [Text]
  | -- | Transient error; optional retry-after in seconds
    TemporaryFailure (Maybe Int)
  | InternalFailure Text
  deriving stock (Show)
