{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Provider.FCM (FcmState, makeFcmState, fcmDispatch) where

import Config (GcmConfig (..))
import Control.Monad.IO.Class (liftIO)
import Data.Aeson (Object, Options (..), ToJSON (..), camelTo2, defaultOptions, encode, genericToJSON, toJSON)
import Data.Aeson qualified as Aeson
import Data.Maybe (fromMaybe)
import Data.Text (Text, pack, unpack)
import Data.Text.Lazy qualified as TL
import Data.Text.Lazy.Encoding (decodeUtf8)
import GHC.Generics (Generic)
import Katip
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
  , fsLogEnv :: !LogEnv
  }

makeFcmState :: LogEnv -> GcmConfig -> IO FcmState -- FIXME: use Implicit params in feautre
makeFcmState le cfg = do
  sa <- loadServiceAccount (unpack (serviceAccountFile cfg))
  tc <- newTokenCache
  mgr <- newTlsManager
  pure
    FcmState
      { fsManager = mgr
      , fsTokenCache = tc
      , fsServiceAccount = sa
      , fsProjectId = projectId cfg
      , fsLogEnv = le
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

fcmDataToObject :: FcmData -> Object
fcmDataToObject d = case toJSON d of
  Aeson.Object o -> o
  _ -> mempty

-- ---------------------------------------------------------------------
-- Dispatch
-- ---------------------------------------------------------------------

fcmDispatch :: FcmState -> Notification -> Device -> Text -> IO DispatchResult
fcmDispatch st n device _reqId =
  runKatipContextT (fsLogEnv st) (mempty :: LogContexts) "FCM_PROVIDER" $ do
    tok <- liftIO $ getCachedToken (fsTokenCache st) (fsServiceAccount st)
    let fcmData = buildFcmData n
        msg =
          FcmMessage
            { fmToken = pushkey device
            , fmNotification = Nothing
            , fmAndroid = Just (AndroidConfig (fcmPriority (prio n)) (Just "3600s"))
            , fmData = Just (fcmDataToObject fcmData)
            }
    $(logTM) DebugS
      $ logStr
      $ "FCM data payload: " <> TL.unpack (decodeUtf8 (encode fcmData))
    result <- liftIO $ sendPush (fsManager st) (fsProjectId st) (unAccessToken tok) msg
    case result of
      Right _ -> pure (Processed [])
      Left (FcmPermanent e) -> do
        $(logTM) WarningS (logStr ("FCM permanent error: " <> show e))
        pure (Processed [pushkey device])
      Left (FcmTemporary e) -> do
        $(logTM) WarningS (logStr ("FCM temporary error: " <> show e))
        pure (TemporaryFailure Nothing)
      Left (FcmNetwork e) -> do
        $(logTM) ErrorS (logStr ("FCM network error: " <> show e))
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
