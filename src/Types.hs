{-# LANGUAGE OverloadedStrings #-}

{- HLINT ignore "Use newtype instead of data" -}
module Types where

import Data.Aeson
import Data.Text
import GHC.Generics

data NotifyRes = NotifyRes {rejected :: [Text]}
  deriving stock (Generic, Show)
  deriving anyclass (ToJSON)

data PushNotification = PushNotification {notification :: Notification}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON, ToJSON)

data Notification = PushNotify
  { content :: Maybe Value
  , counts :: Maybe Counts
  , devices :: ![Device]
  , eventId :: Maybe Text
  , prio :: Maybe Text
  , roomAlias :: Maybe Text
  , roomId :: Maybe Text
  , roomName :: Maybe Text
  , sender :: Maybe Text
  , senderDisplayName :: Maybe Text
  , userInTarget :: Maybe Bool
  , typeNotify :: Maybe Text
  }
  deriving stock (Generic, Show)
instance FromJSON Notification where
  parseJSON = withObject "notification" $ \o ->
    PushNotify
      <$> o .:? "content"
      <*> o .:? "counts"
      <*> o .: "devices"
      <*> o .:? "event_id"
      <*> o .:? "prio"
      <*> o .:? "room_alias"
      <*> o .:? "room_id"
      <*> o .:? "room_name"
      <*> o .:? "sender"
      <*> o .:? "sender_display_name"
      <*> o .:? "user_is_target"
      <*> o .:? "type"
instance ToJSON Notification where
  toJSON = genericToJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

data Counts = Counts
  { unread :: Maybe Int
  , missedCalls :: Maybe Int
  }
  deriving stock (Generic, Show)
instance FromJSON Counts where
  parseJSON = withObject "counts" $ \o -> genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_'} $ Object o
instance ToJSON Counts where
  toJSON = genericToJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

data Device = Device
  { appId :: !Text
  , pushkey :: !Text
  , devData :: Maybe PusherData
  , pushkeyTs :: Maybe Text
  , tweaks :: Maybe Tweaks
  }
  deriving stock (Generic, Show)
instance FromJSON Device where
  parseJSON = withObject "devices" $ \o ->
    Device
      <$> o .: "app_id"
      <*> o .: "pushkey"
      <*> o .:? "data"
      <*> o .:? "pushkey_ts"
      <*> o .:? "tweaks"
instance ToJSON Device where
  toJSON = genericToJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

newtype Tweaks = Tweaks {sound :: Text}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON, ToJSON)

newtype PusherData = PusherData {format :: Text}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON, ToJSON)
