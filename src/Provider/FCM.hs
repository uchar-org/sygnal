{-# LANGUAGE OverloadedStrings #-}

module Provider.FCM (FcmState, makeFcmState, fcmDispatch) where

import Config (GcmConfig (..))
import Data.Aeson (Object, Options (..), ToJSON (..), camelTo2, defaultOptions, genericToJSON, toJSON)
import Data.Aeson qualified as Aeson
import Data.Maybe (fromMaybe)
import Data.Text (Text, pack, unpack)
import GHC.Generics (Generic)
import Network.HTTP.Client (Manager)
import Network.HTTP.Client.TLS (newTlsManager)
import Notify.FCM
import Notify.FCMAuth (AccessToken (..), ServiceAccount, TokenCache, getCachedToken, loadServiceAccount, newTokenCache)
import Types

data FcmState = FcmState
  { fsManager :: !Manager
  , fsTokenCache :: !TokenCache
  , fsServiceAccount :: !ServiceAccount
  , fsProjectId :: !Text
  }

makeFcmState :: GcmConfig -> IO FcmState
makeFcmState cfg = do
  sa <- loadServiceAccount (unpack (serviceAccountFile cfg))
  tc <- newTokenCache
  mgr <- newTlsManager
  pure
    FcmState
      { fsManager = mgr
      , fsTokenCache = tc
      , fsServiceAccount = sa
      , fsProjectId = projectId cfg
      }

-- ---------------------------------------------------------------------
-- Typed FCM data payload
-- ---------------------------------------------------------------------

data FcmData = FcmData
  { fdEventId :: !(Maybe Text)
  , fdRoomId :: !(Maybe Text)
  , fdType :: !(Maybe Text)
  , fdSender :: !(Maybe Text)
  , fdSenderDisplayName :: !(Maybe Text)
  , fdRoomName :: !(Maybe Text)
  , fdRoomAlias :: !(Maybe Text)
  , fdMembership :: !(Maybe Text)
  , fdPrio :: !Text
  , fdUnread :: !(Maybe Text)
  , fdMissedCalls :: !(Maybe Text)
  }
  deriving (Generic, Show)

fcmDataOptions :: Options
fcmDataOptions =
  defaultOptions
    { fieldLabelModifier = camelTo2 '_' . drop 2
    , omitNothingFields = True
    }

instance ToJSON FcmData where
  toJSON = genericToJSON fcmDataOptions

toObject :: FcmData -> Object
toObject d = case toJSON d of
  Aeson.Object o -> o
  _ -> mempty

-- ---------------------------------------------------------------------
-- Dispatch
-- ---------------------------------------------------------------------

fcmDispatch :: FcmState -> Notification -> Device -> Text -> IO DispatchResult
fcmDispatch st n device _reqId = do
  tok <- getCachedToken (fsTokenCache st) (fsServiceAccount st)
  let msg =
        FcmMessage
          { fmToken = pushkey device
          , fmNotification = Nothing
          , fmAndroid = Just (AndroidConfig (fcmPriority (prio n)) (Just "3600s"))
          , fmData = Just (toObject (buildFcmData n))
          }
  result <- sendPush (fsManager st) (fsProjectId st) (unAccessToken tok) msg
  pure $ case result of
    Right _ -> Processed []
    Left (FcmPermanent _) -> Processed [pushkey device]
    Left (FcmTemporary _) -> TemporaryFailure Nothing
    Left (FcmNetwork _) -> TemporaryFailure Nothing

fcmPriority :: Maybe Text -> Text
fcmPriority (Just "low") = "NORMAL"
fcmPriority _ = "HIGH"

buildFcmData :: Notification -> FcmData
buildFcmData n =
  FcmData
    { fdEventId = eventId n
    , fdRoomId = roomId n
    , fdType = typeNotify n
    , fdSender = sender n
    , fdSenderDisplayName = senderDisplayName n
    , fdRoomName = roomName n
    , fdRoomAlias = roomAlias n
    , fdMembership = membership n
    , fdPrio = fromMaybe "high" (prioData <$> prio n)
    , fdUnread = pack . show <$> (counts n >>= unread)
    , fdMissedCalls = pack . show <$> (counts n >>= missedCalls)
    }
 where
  prioData "low" = "normal" :: Text
  prioData _ = "high"
