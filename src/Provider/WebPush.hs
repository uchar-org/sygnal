{-# LANGUAGE OverloadedStrings #-}

-- module Provider.WebPush (WebPushState, makeWebPushState, webPushDispatch) where

-- import Config (WebPushConfig)
-- import Data.Text (Text)
-- import Types

-- newtype WebPushState = WebPushState WebPushConfig

-- makeWebPushState :: WebPushConfig -> IO WebPushState
-- makeWebPushState = pure . WebPushState

-- webPushDispatch :: WebPushState -> Notification -> Device -> Text -> IO DispatchResult
-- webPushDispatch _st _n _device _reqId =
--   pure (InternalFailure "WebPush: not yet implemented")


module Provider.WebPush (WebPushState, makeWebPushState, webPushDispatch) where

import Config (WebPushConfig)
-- import Control.Monad.IO.Class (liftIO)
import Data.Aeson (Object, Options (..), ToJSON (..), camelTo2, defaultOptions, genericToJSON, toJSON)
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KM
-- import Data.Aeson.Types (parseMaybe)
-- import Data.Maybe (fromMaybe)
import Data.Text (Text, pack, unpack)
import Data.Text qualified as T
import GHC.Generics (Generic)
import Katip
import Network.HTTP.Client (Manager, ManagerSettings (..), newManager)
import Network.HTTP.Client.TLS (tlsManagerSettings)
import Notify.FCM
import Notify.FCMAuth (AccessToken (..), ServiceAccount, TokenCache, getCachedToken, loadServiceAccount, newTokenCache)
import Types
-- import Sygnal.Logger (logError, logWarn)
-- import Types
-- import qualified Config as Provider

data WebPushState = WebPushState WebPushConfig

makeWebPushState :: WebPushConfig -> IO WebPushState
makeWebPushState cfg = do
  sa <- loadServiceAccount (unpack (serviceAccountFile cfg))
  tc <- newTokenCache
  mgr <- newManager tlsManagerSettings{managerConnCount = 64}
  pure
    WebPushState
      { wpVapidPrivateKey = mgr
      , wpVapidPublicKey =
      , wpInflightLimit :: !(Maybe Int)
      }
      -- { wpManager = mgr
      -- , wpTokenCache = tc
      -- , wpServiceAccount = sa
      -- , wpProjectId = projectId cfg
      -- }

-- ---------------------------------------------------------------------
-- Typed Web data payload
-- ---------------------------------------------------------------------

data WebPushData = WebPushData
  { wpEventId :: !(Maybe Text)
  , wpRoomId :: !(Maybe Text)
  , wpType :: !(Maybe Text)
  , wpSender :: !(Maybe Text)
  , wpSenderDisplayName :: !(Maybe Text)
  , wpContentMsgtype :: !(Maybe Text)
  , wpContentBody :: !(Maybe Text)
  , wpRoomName :: !(Maybe Text)
  , wpRoomAlias :: !(Maybe Text)
  , wpMembership :: !(Maybe Text)
  , wpPrio :: !Text
  , wpUnread :: !(Maybe Text)
  , wpMissedCalls :: !(Maybe Text)
  }
  deriving (Generic, Show)

webPushDataOptions :: Options
webPushDataOptions =
  defaultOptions
    { fieldLabelModifier = camelTo2 '_' . drop 2
    , omitNothingFields = True
    }

instance ToJSON WebPushData where
  toJSON = genericToJSON webPushDataOptions

webPushDataToObject :: WebPushData -> Object
webPushDataToObject d = case toJSON d of
  Aeson.Object o -> o
  _ -> mempty

onlyStrings :: Object -> Object
onlyStrings = KM.filter (\case Aeson.String _ -> True; _ -> False)

-- ---------------------------------------------------------------------
-- Dispatch
-- ---------------------------------------------------------------------

webPushDispatch :: (?logEnv :: LogEnv) => WebPushState -> Notification -> Device -> Text -> IO DispatchResult
webPushDispatch st n device reqId =
  let nmsps = Namespace $ [T.pack ("FCM_PROVIDER :" <> show reqId)]
   in runKatipContextT ?logEnv (mempty :: LogContexts) nmsps $ do
        tok <- liftIO $ getCachedToken (fsTokenCache st) (fsServiceAccount st)
        let webPushData = buildWebPushData n
            extra = maybe mempty onlyStrings (devData device >>= defaultPayload)
            msg =
              FcmMessage
                { fmToken = pushkey device
                , fmNotification = Nothing
                , fmAndroid = Just (AndroidConfig (webPushPriority (prio n)) (Just "3600s"))
                , fmData = Just (webPushDataToObject webPushData <> extra)
                }
        result <- liftIO $ sendPush (fsManager st) (fsProjectId st) (unAccessToken tok) msg
        case result of
          Right _ -> pure (Processed [])
          Left (FcmPermanent e) -> do
            logWarn $ logStr $ "FCM permanent error: " <> show e
            pure (Processed [pushkey device])
          Left (FcmTemporary FcmPermissionDenied) -> do
            logError
              "FCM PERMISSION_DENIED — verify service account has Firebase Cloud Messaging API access, here: https://stackoverflow.com/questions/65399361/fcm-error-sender-id-mismatch-permission-denied"
            pure (InternalFailure "FCM PERMISSION_DENIED")
          Left (FcmTemporary e) -> do
            logWarn $ logStr $ "FCM temporary error: " <> show e
            pure (TemporaryFailure Nothing)
          Left (FcmNetwork e) -> do
            logError $ logStr $ "FCM network error: " <> show e
            pure (TemporaryFailure Nothing)

webPushPriority :: Maybe Text -> Text
webPushPriority (Just "low") = "NORMAL"
webPushPriority _ = "HIGH"

buildWebPushData :: Notification -> WebPushData
buildWebPushData n =
  WebPushData
    { wpEventId = eventId n
    , wpRoomId = roomId n
    , wpType = typeNotify n
    , wpSender = sender n
    , wpSenderDisplayName = senderDisplayName n
    , wpContentMsgtype = contentField "msgtype" n
    , wpContentBody = contentField "body" n
    , wpRoomName = roomName n
    , wpRoomAlias = roomAlias n
    , wpMembership = membership n
    , wpPrio = fromMaybe "high" (prioData <$> prio n)
    , wpUnread = pack . show <$> (counts n >>= unread)
    , wpMissedCalls = pack . show <$> (counts n >>= missedCalls)
    }
 where
  prioData "low" = "normal" :: Text
  prioData _ = "high"

contentField :: Aeson.Key -> Notification -> Maybe Text
contentField k n = content n >>= parseMaybe (Aeson.withObject "content" (Aeson..: k))
