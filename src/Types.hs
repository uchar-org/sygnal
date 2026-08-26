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
  deriving anyclass (FromJSON)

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
  , userIsTarget :: Maybe Bool
  , typeNotify :: Maybe Text
  , membership :: Maybe Text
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
      <*> o .:? "membership"
-- instance ToJSON Notification where
--   toJSON = genericToJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

data Counts = Counts
  { unread :: Maybe Int
  , missedCalls :: Maybe Int
  }
  deriving stock (Generic, Show)
instance FromJSON Counts where
  -- parseJSON = withObject "counts" $ \o -> genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_'} $ Object o
  parseJSON = genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}
-- instance ToJSON Counts where
--   toJSON = genericToJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

data Device = Device
  { appId :: !Text
  , pushkey :: !Text
  , devData :: Maybe PusherData
  , pushkeyTs :: Maybe Int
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
-- instance ToJSON Device where
--   toJSON = genericToJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

newtype Tweaks = Tweaks {sound :: Maybe Text}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON)

data PusherData = PusherData
  { format :: Maybe Text
  , defaultPayload :: Maybe DefaultPayload
  }
  deriving stock (Generic, Show)
instance FromJSON PusherData where
  parseJSON = genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_'}

newtype DefaultPayload = DefaultPayload {cs :: Maybe Text}
  deriving stock (Generic, Show)
  deriving anyclass (FromJSON)

type AppId = Text
