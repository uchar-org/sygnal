{-# LANGUAGE OverloadedStrings #-}

module Provider.FCM (FcmState, makeFcmState, fcmDispatch) where

import Config (GcmConfig (..))
import Control.Monad.IO.Class (liftIO)
import Data.Aeson (Object, Options (..), ToJSON (..), camelTo2, defaultOptions, encode, genericToJSON, toJSON)
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (parseMaybe)
import Data.Maybe (fromMaybe)
import Data.Text (Text, pack, unpack)
import Data.Text qualified as T
import Data.Text.Lazy qualified as TL
import Data.Text.Lazy.Encoding (decodeUtf8)
import GHC.Generics (Generic)
import Katip
import Network.HTTP.Client (Manager)
import Network.HTTP.Client.TLS (newTlsManager)
import Notify.FCM
import Notify.FCMAuth (AccessToken (..), ServiceAccount, TokenCache, getCachedToken, loadServiceAccount, newTokenCache)
import Sygnal.Logger (logDebug, logError, logWarn)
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
  , fdContentMsgtype :: !(Maybe Text)
  , fdContentBody :: !(Maybe Text)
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

fcmDataToObject :: FcmData -> Object
fcmDataToObject d = case toJSON d of
  Aeson.Object o -> o
  _ -> mempty

onlyStrings :: Object -> Object
onlyStrings = KM.filter (\case Aeson.String _ -> True; _ -> False)

-- ---------------------------------------------------------------------
-- Dispatch
-- ---------------------------------------------------------------------

fcmDispatch :: (?logEnv :: LogEnv) => FcmState -> Notification -> Device -> Text -> IO DispatchResult
fcmDispatch st n device reqId =
  let nmsps = Namespace $ [T.pack ("FCM_PROVIDER :" <> show reqId)]
   in runKatipContextT ?logEnv (mempty :: LogContexts) nmsps $ do
        tok <- liftIO $ getCachedToken (fsTokenCache st) (fsServiceAccount st)
        let fcmData = buildFcmData n
            extra = maybe mempty onlyStrings (devData device >>= defaultPayload)
            msg =
              FcmMessage
                { fmToken = pushkey device
                , fmNotification = Nothing
                , fmAndroid = Just (AndroidConfig (fcmPriority (prio n)) (Just "3600s"))
                , fmData = Just (fcmDataToObject fcmData <> extra)
                }
        logDebug $ logStr $ "FCM data payload: " <> TL.unpack (decodeUtf8 (encode fcmData))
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
    , fdContentMsgtype = contentField "msgtype" n
    , fdContentBody = contentField "body" n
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

contentField :: Aeson.Key -> Notification -> Maybe Text
contentField k n = content n >>= parseMaybe (Aeson.withObject "content" (Aeson..: k))
